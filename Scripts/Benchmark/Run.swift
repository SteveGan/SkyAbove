import AppKit
import Observation
import os

// This entry point replaces the application entry point in a disposable copy only.
@main
@MainActor
enum ResourceBenchmark {
    struct Sample {
        let time = CACurrentMediaTime()
        let usage: rusage_info_v6
        let cpu: Double
        init() {
            var counters = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &counters) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
                }
            }
            precondition(status == 0)
            usage = counters
            var times = rusage()
            precondition(getrusage(RUSAGE_SELF, &times) == 0)
            cpu = Double(times.ru_utime.tv_sec + times.ru_stime.tv_sec)
                + Double(times.ru_utime.tv_usec + times.ru_stime.tv_usec) / 1e6
        }

        func report(from first: Sample) -> String {
            let elapsed = time - first.time
            let old = first.usage
            let values = [elapsed, (cpu - first.cpu) * 100 / elapsed,
                          Double(usage.ri_interrupt_wkups - old.ri_interrupt_wkups) / elapsed,
                          Double(usage.ri_energy_nj - old.ri_energy_nj) / 1e6 / elapsed,
                          Double(usage.ri_phys_footprint) / 1_048_576,
                          Double(usage.ri_lifetime_max_phys_footprint) / 1_048_576,
                          Double(usage.ri_diskio_byteswritten - old.ri_diskio_byteswritten)]
            return values.map { String(format: "%.4f", $0) }.joined(separator: ",")
        }
    }

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task {
            do {
                try await run()
                exit(0)
            } catch {
                print("Benchmark failed", error)
                exit(1)
            }
        }
        application.run()
    }

    static func run() async throws {
        let seconds = Int(CommandLine.arguments[1])!
        let rounds = Int(CommandLine.arguments[2])!
        let suite = "SkyAbove.benchmark.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Preferences(span: 1_000, mapStyle: .explore, hasChosenLocation: true)
        settings.save(to: defaults)
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let provider = AppleImagery { map, _, scale in
            Canvas.image(size: map.size, scale: scale) { ctx in
                ctx.setFillColor(0x203345.ink())
                ctx.fill(map.bounds)
            }!
        }
        let desktop = Desktop(frame: frame, scale: 2, imagery: provider)
        // Keep the synthetic map behind the real wallpaper in both phases.
        desktop.window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        let fixture = URL(fileURLWithPath: CommandLine.arguments[3])
        let orbits = SatelliteService(cacheURL: fixture, download: { throw URLError(.notConnectedToInternet) })
        let rows = (0..<180).map { i in
            let p = settings.fixedCenter.moved(bearing: Double(i * 137), kilometers: Double(35 + i % 235))
            return """
            {"hex":"abc\(i)","flight":"UAL\(i)","lat":\(p.latitude),"lon":\(p.longitude),"gs":400,"t":"B738","track":\(i*2),"alt_baro":30000,"seen_pos":0}
            """
        }.joined(separator: ",")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let firstResponse = OSAllocatedUnfairLock(initialState: 0.0)
        let aircraft = FlightService { request in
            calls.withLock { $0 += 1 }
            let json = """
            {"now":\(Date.now.timeIntervalSince1970*1000),"ac":[\(rows)]}
            """
            let body = Data(json.utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            firstResponse.withLock { if $0 == 0 { $0 = CACurrentMediaTime() } }
            return (body, response)
        }
        let model = try AppModel(atlas: MapData(), defaults: defaults, aircraft: aircraft,
                                 orbits: orbits, makeDesktops: { [desktop] })
        let panel = ControlPanel(model: model, updates: nil)
        defer { model.stop(); withExtendedLifetime(panel) {} }
        let firstDraw = OSAllocatedUnfairLock(initialState: 0.0)
        withObservationTracking {
            _ = model.flightCount
        } onChange: {
            firstDraw.withLock { $0 = CACurrentMediaTime() }
        }
        model.resetScreens()
        model.setOnline(true)
        print("mode,round,seconds,cpu_pct,interrupts_s,process_mw,footprint_mib,peak_mib,write_b,requests,planes,orbits")
        for covered in [false, true] {
            #if HAS_COVERAGE
            desktop.setCovered(covered)
            #endif
            try await Task.sleep(for: .seconds(5))
            if !covered && (model.flightCount != 180 || model.satelliteNote != nil) {
                throw URLError(.cannotLoadFromNetwork)
            }
            if !covered {
                let latency = firstDraw.withLock { $0 } - firstResponse.withLock { $0 }
                FileHandle.standardError.write(Data("First flight layer update after response: \(latency * 1000) ms\n".utf8))
            }
            for round in 1...rounds {
                let count = calls.withLock { $0 }
                let start = Sample()
                try await Task.sleep(for: .seconds(seconds))
                let result = Sample().report(from: start)
                let requests = calls.withLock { $0 } - count
                print("\(covered ? "covered" : "visible"),\(round),\(result),\(requests),\(model.flightCount),\(model.satelliteCount)")
                fflush(nil)
            }
        }
    }
}
