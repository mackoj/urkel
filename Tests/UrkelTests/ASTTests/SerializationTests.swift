#if URKEL_SERIALIZATION
import Foundation
import Serialization
import SerializationJSON
import Testing
import UrkelAST
import UrkelParser
import UrkelSerialization

/// The AST through swift-serialization, and its JSON against Codable's: each must read what the other writes.
@Suite("AST serialization")
struct SerializationTests {
    static let machines: [URL] = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let showcase = root.appendingPathComponent("Examples/Showcase")
        return ["Sources/Showcase", "Planned"].flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(
                at: showcase.appendingPathComponent(folder), includingPropertiesForKeys: nil)) ?? []
        }.filter { $0.pathExtension == "urkel" }
    }()

    private func serialize(_ file: UrkelFile) throws -> [UInt8] {
        try JSONSerializer().serialize(file) { bytes in bytes.withUnsafeBytes { unsafe Array($0) } }
    }

    private func deserialize(_ bytes: [UInt8]) throws -> UrkelFile {
        try JSONDeserializer().deserialize(UrkelFile.self, from: bytes.span.bytes)
    }

    @Test func showcaseIsFound() {
        #expect(Self.machines.count > 20)
    }

    @Test(arguments: machines) func roundTrips(machine: URL) throws {
        let file = try UrkelParser.parse(String(contentsOf: machine, encoding: .utf8))
        #expect(try deserialize(serialize(file)) == file)
    }

    @Test(arguments: machines) func codableReadsWhatItWrites(machine: URL) throws {
        let file = try UrkelParser.parse(String(contentsOf: machine, encoding: .utf8))
        #expect(try JSONDecoder().decode(UrkelFile.self, from: Data(serialize(file))) == file)
    }

    @Test(arguments: machines) func itReadsWhatCodableWrites(machine: URL) throws {
        let file = try UrkelParser.parse(String(contentsOf: machine, encoding: .utf8))
        #expect(try deserialize(Array(JSONEncoder().encode(file))) == file)
    }

    @Test(arguments: [#"{"machineName":42}"#, #"{"machineName":"M"}"#, "[]", "{"])
    func malformedJSONIsRejected(json: String) {
        #expect(throws: DeserializationError.self) { try deserialize(Array(json.utf8)) }
    }
}
#endif
