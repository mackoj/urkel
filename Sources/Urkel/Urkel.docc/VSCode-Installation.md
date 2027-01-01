# Installing Urkel in VS Code

Editor support is in two other repositories:

- [`urkel-tools`](https://github.com/mackoj/urkel-tools) has the language server, `urkel-lsp`.
- [`urkel-vscode-lang`](https://github.com/mackoj/urkel-vscode-lang) has the extension that recognizes `.urkel` files
  and starts the server.

## Setup

1. Build the server:

   ```bash
   git clone https://github.com/mackoj/urkel-tools.git
   cd urkel-tools
   swift build -c release --product urkel-lsp
   ```

2. Install the extension: follow the README of `urkel-vscode-lang`.

3. Set the absolute path of the server in the VS Code settings:

   ```json
   {
     "urkel.languageServer.path": "/path/to/urkel-tools/.build/release/urkel-lsp"
   }
   ```

Open a `.urkel` file with a mistake in it: a diagnostic should appear.
