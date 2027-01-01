import ArgumentParser
import Foundation
import Urkel

@main
struct UrkelCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "urkel",
        abstract: "Urkel — type-safe state machine code generator",
        subcommands: [Generate.self, Watch.self, Validate.self]
    )
}

extension UrkelCLI {
    struct Generate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Generate Swift code from .urkel files"
        )

        @Argument(help: "Input .urkel file or directory")
        var input: String

        @Option(name: .shortAndLong, help: "Output directory")
        var output: String

        @Option(name: .long, help: "Template file path")
        var template: String? = nil

        @Option(name: .long, help: "Output file extension")
        var ext: String? = nil

        @Option(name: .long, help: "Target language")
        var lang: String? = nil

        @Option(name: .long, parsing: .upToNextOption, help: "Swift import statement(s)")
        var swiftImport: [String] = []

        @Option(name: .long, parsing: .upToNextOption, help: "Template import(s)")
        var templateImport: [String] = []

        @Flag(name: .long, help: "Also emit the swift-dependencies conformance (DependencyKey, DependencyValues)")
        var dependencyClient: Bool = false

        @Flag(name: .long, help: "Print effective configuration and exit")
        var printEffectiveConfig: Bool = false

        mutating func run() async throws {
            let swiftImports = normalizeImports(swiftImport)
            let templateImports = normalizeImports(templateImport)
            let generator = UrkelGenerator()

            // Not `fileExists(atPath:isDirectory:)`: its `ObjCBool` out-pointer is unsafe under SE-0458.
            if (try? URL(fileURLWithPath: input).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                _ = try generator.generateDirectory(
                    inputDirectoryPath: input,
                    outputPath: output,
                    templatePath: template,
                    outputExtension: ext,
                    language: lang,
                    swiftImports: swiftImports.isEmpty ? nil : swiftImports,
                    templateImports: templateImports.isEmpty ? nil : templateImports,
                    dependencyClient: dependencyClient ? true : nil,
                    verboseConfiguration: printEffectiveConfig
                )
            } else {
                _ = try generator.generate(
                    inputPath: input,
                    outputPath: output,
                    templatePath: template,
                    outputExtension: ext,
                    language: lang,
                    swiftImports: swiftImports.isEmpty ? nil : swiftImports,
                    templateImports: templateImports.isEmpty ? nil : templateImports,
                    dependencyClient: dependencyClient ? true : nil,
                    verboseConfiguration: printEffectiveConfig
                )
            }
        }
    }

    struct Watch: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Watch a directory for .urkel changes and regenerate"
        )

        @Argument(help: "Input directory to watch")
        var input: String

        @Option(name: .shortAndLong, help: "Output directory")
        var output: String

        @Option(name: .long, help: "Template file path")
        var template: String? = nil

        @Option(name: .long, help: "Output file extension")
        var ext: String? = nil

        @Option(name: .long, help: "Target language")
        var lang: String? = nil

        @Option(name: .long, parsing: .upToNextOption, help: "Swift import statement(s)")
        var swiftImport: [String] = []

        @Option(name: .long, parsing: .upToNextOption, help: "Template import(s)")
        var templateImport: [String] = []

        @Flag(name: .long, help: "Also emit the swift-dependencies conformance (DependencyKey, DependencyValues)")
        var dependencyClient: Bool = false

        @Flag(name: .long, help: "Print effective configuration and exit")
        var printEffectiveConfig: Bool = false

        mutating func run() async throws {
            let swiftImports = normalizeImports(swiftImport)
            let templateImports = normalizeImports(templateImport)
            try await UrkelWatchService().run(
                inputDirectory: input,
                outputDirectory: output,
                templatePath: template,
                outputExtension: ext,
                language: lang,
                swiftImports: swiftImports,
                templateImports: templateImports,
                dependencyClient: dependencyClient ? true : nil,
                verboseConfiguration: printEffectiveConfig
            )
        }
    }

    struct Validate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Validate a .urkel file and report diagnostics"
        )

        @Argument(help: "Input .urkel file")
        var input: String

        @Flag(name: .long, help: "Output diagnostics as JSON")
        var json: Bool = false

        mutating func run() async throws {
            let url = URL(fileURLWithPath: input)
            let source = try String(contentsOf: url, encoding: .utf8)
            let fallback = url.deletingPathExtension().lastPathComponent
            let file = try UrkelParser().parse(source: source, machineNameFallback: fallback)
            let diagnostics = UrkelValidator.validate(file)

            if json {
                let items = diagnostics.map { d -> [String: String] in
                    ["severity": d.severity == .error ? "error" : "warning",
                     "code": d.code.rawValue,
                     "message": d.message]
                }
                let data = try JSONSerialization.data(withJSONObject: items, options: .prettyPrinted)
                print(String(data: data, encoding: .utf8) ?? "[]")
            } else {
                for d in diagnostics {
                    let sev = d.severity == .error ? "error" : "warning"
                    FileHandle.standardError.write(Data("\(sev): \(d.message)\n".utf8))
                }
            }

            if diagnostics.contains(where: { $0.severity == .error }) {
                throw ExitCode.failure
            }
        }
    }
}

private func normalizeImports(_ raw: [String]) -> [String] {
    raw.flatMap { $0.components(separatedBy: ",") }
       .map { $0.trimmingCharacters(in: .whitespaces) }
       .filter { !$0.isEmpty }
}
