# The language server (noxlsp)

`noxlsp` is a [Language Server Protocol](https://microsoft.github.io/language-server-protocol/) server for Nox that speaks JSON-RPC over standard input/output. It ships in the release archive next to `noxc`. It is written in Nox (`selfhost/noxlsp.nox`) and uses the same lexer, parser, module loader, type checker and formatter as `noxc`, so diagnostics and formatting match the compiler exactly.

## Capabilities

| LSP feature | What you get |
|---|---|
| `textDocument/publishDiagnostics` | syntax and type errors with exact spans, as you type |
| `textDocument/completion` | names in scope, standard-library modules and members |
| `textDocument/hover` | the type of the symbol under the cursor |
| `textDocument/definition` | go to a definition in this file, or in the file an `import` / `from` names |
| `textDocument/references` | uses of the same binding; the innermost scope wins |
| `textDocument/rename` | a workspace edit for that binding (the server does not write files itself) |
| `textDocument/documentSymbol` | outline of top-level functions, classes and methods |
| `textDocument/signatureHelp` | the parameter list of the call under the cursor |
| `textDocument/semanticTokens/full` | identifier kinds (function, class, parameter, variable); keywords and strings stay with the TextMate grammar |
| `textDocument/inlayHint` | parameter names at call sites; types already written in the source are not repeated |
| `textDocument/codeAction` | one fix: replace tab indentation with four spaces |
| `textDocument/formatting` | the standard formatter ([Formatter](formatter.md)) |

Diagnostics come from the same front end as `noxc check`, so editor and command line always agree. Cross-file navigation opens the target file on its own; the compiler's merged module is not used, because that merge shifts spans away from the bytes in the editor.

Positions (since 2.9.0): the server answers `initialize` with a `positionEncoding`. If the client lists `"utf-8"` in `capabilities.general.positionEncodings`, the
server picks UTF-8 and `character` counts bytes. Otherwise it uses the LSP default, UTF-16: `character` counts UTF-16 code units, so a line with `ğ` or `🌙` before a
name still puts hover, rename and highlighting on the right characters. Earlier versions always sent byte columns.

## Using it

Any LSP client works: configure it to run `noxlsp` for `*.nox` files. The VS Code extension does this for you ([Editors](../install/editors.md)); set `nox.languageServerPath` if `noxlsp` is not on `PATH`.

```sh
noxlsp     # reads LSP messages on stdin, writes responses on stdout
```
