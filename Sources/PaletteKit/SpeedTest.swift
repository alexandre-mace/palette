// Le débit de la connexion, mesuré par l'outil de macOS (`networkQuality`) avec les serveurs d'Apple.
import Foundation

struct Speed: Equatable {
    /// En mégabits par seconde.
    let down: Double
    let up: Double
    /// En millisecondes.
    let latency: Double

    init?(json: Data) {
        guard let values = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let down = values["dl_throughput"] as? Double, let up = values["ul_throughput"] as? Double,
              down > 0, up > 0 else { return nil }
        (self.down, self.up, latency) = (down / 1_000_000, up / 1_000_000, values["base_rtt"] as? Double ?? 0)
    }

    static func rate(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)).locale(Locale(identifier: "fr_FR")))
    }

    var text: String {
        "Descendant \(Self.rate(down)) Mbit/s, montant \(Self.rate(up)) Mbit/s, latence \(Int(latency.rounded())) ms"
    }
}

enum SpeedState: Equatable { case running, done(Speed), failed }

final class SpeedTest {
    private var process: Process?

    /// L'un après l'autre (`-s`) : mesurés ensemble, l'envoi et la réception se prennent du débit.
    func run(_ completion: @escaping (Speed?) -> Void) {
        cancel()
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
        process.arguments = ["-s", "-c", "-M", "14"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return completion(nil) }
        self.process = process
        DispatchQueue.global(qos: .userInitiated).async {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            DispatchQueue.main.async {
                // Un test annulé, ou remplacé par un autre, ne répond pas.
                guard self.process === process else { return }
                self.process = nil
                completion(Speed(json: data))
            }
        }
    }

    func cancel() {
        process?.terminate()
        process = nil
    }
}
