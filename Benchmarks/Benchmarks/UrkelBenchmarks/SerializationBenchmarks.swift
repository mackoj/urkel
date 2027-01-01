#if URKEL_SERIALIZATION
import Benchmark
import Foundation
import SerializationJSON
import UrkelAST
import UrkelSerialization

/// The 200-state AST as JSON: Codable against swift-serialization, on the same value and the same bytes.
func serializationBenchmarks() {
    Benchmark("JSON encode, Codable") { _ in
        blackHole(try JSONEncoder().encode(Fixtures.largeFile))
    }

    Benchmark("JSON encode, swift-serialization") { _ in
        let bytes = try JSONSerializer().serialize(Fixtures.largeFile) { bytes in
            bytes.withUnsafeBytes { unsafe Array($0) }
        }
        blackHole(bytes)
    }

    Benchmark("JSON decode, Codable") { _ in
        blackHole(try JSONDecoder().decode(UrkelFile.self, from: Fixtures.largeJSON))
    }

    Benchmark("JSON decode, swift-serialization") { _ in
        blackHole(try JSONDeserializer().deserialize(UrkelFile.self, from: Fixtures.largeJSON.span.bytes))
    }
}

extension Fixtures {
    static let largeJSON = try! JSONEncoder().encode(largeFile)
}
#endif
