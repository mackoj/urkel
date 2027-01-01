# Build Tool Plugin Configuration

`UrkelPlugin` looks for `urkel-config.json` or `.urkel-config.json` next to each `.urkel` file, then in its parent
directories. The nearest one wins. The `UrkelGenerate` command plugin and the CLI read the same file.

## Example

```json
{
  "accessLevel": "internal",
  "dependencyClient": true,
  "imports": { "swift": ["MyModels"] }
}
```

## Keys

- `accessLevel`: `public` (default) or `internal`.
- `dependencyClient`: `true` also writes the swift-dependencies conformance. The target must then depend on
  `Dependencies`. Off by default.
- `imports`: extra imports per language, such as `imports.swift` and `imports.kotlin`.
- `outputFolder`: folder for the generated files, relative to the generator root. That root is the plugin work
  directory for the build tool plugin.
- `template`: path to a Mustache template, relative to the config file. It takes precedence over `language`.
- `language`: a bundled template, currently `kotlin`.
- `outputExtension`: extension of the generated file, with a template.
- `sourceExtensions`: file extensions to process. Defaults to `["urkel"]`.

`swiftImports` and `templateImports` are rejected with an error: use `imports.swift` and `imports.<language>`.

## Notes

- Changing the config file regenerates the output.
- A build tool plugin can't write into your sources. To commit the generated files, use the `UrkelGenerate` command
  plugin or the CLI.
