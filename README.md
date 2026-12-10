# Local LLM

A one-switch local AI for a Windows gaming PC: **llama.cpp** running **Qwen4-35B-A3B**, a web control panel,
coding agents and reverse-engineering tools. Everything runs on your PC; nothing is sent anywhere.

- **One switch.** Double-click `LLM Server.bat` and the model loads. Close its window and everything stops:
  the model, the agents and the Ghidra server. A Windows job object enforces this, even after a crash.
  Nothing starts with Windows and nothing keeps running in the background.
- **Control panel** at http://localhost:8079:
  - start, restart and shut down the model;
  - live speed, VRAM and RAM;
  - a **RAM limit slider**, which also picks the context size (32k to 256k, or 1M);
  - one-click links to every dashboard and tool;
  - colors, looks and spacing you can change.
- **Coding agents:** OpenCode (web UI and terminal) and Qwen Code, wired to the local model.
- **Reverse engineering:** an OpenCode agent that drives Ghidra (headless, through MCP) and radare2, plus x64dbg with an MCP plugin.
- **Self-contained.** Everything installs inside this folder, including private copies of Node.js, Java, Python and uv.
  Nothing is added to the system PATH. To uninstall, delete the folder.

## Requirements

| | Minimum | Tested on |
|---|---|---|
| OS | Windows 10 (1803+) or 11, 64-bit | Windows 11 |
| GPU | NVIDIA with a current driver (CUDA 13.5 build) | RTX 4070, 12 GB |
| RAM | 24 GB (32 GB recommended) | 32 GB |
| Disk | ~45 GB free, preferably on an SSD | SATA SSD |
| CPU | any modern x64 | Ryzen 7 7800X3D |

The settings and the RAM/speed table are tuned for 12 GB of VRAM and 32 GB of RAM. Other hardware works, but the
panel's speed estimates are only a guide there: re-measure with `dev\memprobe.ps1` (see the developer docs).

## Install

1. Download this repository (**Code → Download ZIP**, then unzip) or `git clone` it to the drive where you want it.
   An SSD is best: the model reads part of itself from disk while it works.
2. Double-click **`Install.bat`** and answer the questions:
   - **Model:** Qwen4-35B-A3B, 36 GB from Hugging Face.
   - **Coding agents:** about 0.5 GB.
   - **Reverse-engineering tools:** about 3 GB.
   - **Shortcuts:** desktop and Start menu.

The installer is safe to run again. Finished parts are skipped and interrupted downloads resume, so if the model
download stops, just run it again.

Command-line options (`powershell -ExecutionPolicy Bypass -File install.ps1 …`):

| Option | Effect |
|---|---|
| `-Yes` | Install everything without asking |
| `-NoModel` | Skip the model download, e.g. to copy the `.gguf` files into `models\Qwen4-35B-A3B\` yourself |
| `-NoAgents` / `-NoRE` | Skip the coding agents / the reverse-engineering tools |
| `-NoShortcuts` | Don't create shortcuts |
| `-Update` | Update OpenCode, Qwen Code and the MCP bridges to their newest versions |
| `-LlamaTag b13100` | Install another llama.cpp build (the default, `b13083`, is the tested one) |

## Use

- **On:** double-click **LLM Server** (or `LLM Server.bat`). The control panel opens in your browser once the model is ready, after about 20–60 s.
- **Off:** close the *Local LLM* window, or press **Exit** in the panel.
- **Chat:** the panel's **Chat** card, or http://127.0.0.1:8080.
- **Agents:** the panel's **Dashboards & tools** section, or `Agent Shell.bat` for the terminal versions
  (`opencode`, `opencode-re`, `qwen`, `ghidra-mcp`, `ghidra`, `x64dbg`, `r2`).
- **Other apps:** use any OpenAI-compatible client with base URL `http://127.0.0.1:8080/v1`, model `qwen4-35b-a3b` and any key.

The full user guide is [`docs/guide.html`](docs/guide.html). The developer docs ([`docs/developer.html`](docs/developer.html)) cover the
architecture, the panel's HTTP API, configuration, extending agents and tools, and known pitfalls. Both are also served by the panel
at `/guide` and `/dev`.

## What's in this repository

| Path | What |
|---|---|
| `Install.bat`, `install.ps1` | The installer |
| `LLM Server.bat` | The only launcher: starts the panel, which starts the model |
| `panel.ps1`, `panel.html` | The control panel (PowerShell HTTP server + one HTML page, no external resources) |
| `config.ps1` | Server flags, model path, the RAM-limit/context tiers |
| `Agent Shell.bat`, `agents\` | Agent launchers and OpenCode configs |
| `docs\` | User guide and developer docs |
| `dev\` | `smoke-test.ps1` (run after every change), `bench.ps1`, `memprobe.ps1` |

Not in the repository: the model, llama.cpp, and every other downloaded tool. `install.ps1` fetches them from their
official sources, and `.gitignore` keeps them out of git. Your `settings.json` and LAN `api-key.txt` are ignored as well.

## Test

Close LLM Server first, then:

```powershell
.\dev\smoke-test.ps1              # ~15 s, no GPU needed
.\dev\smoke-test.ps1 -WithModel   # ~2 min: also loads the model and checks the kill-on-close guarantee
```

## Third-party software

The installer downloads these from their official release pages; they keep their own licenses:

- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Qwen4-35B-A3B GGUF by Unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF)
- [OpenCode](https://github.com/sst/opencode)
- [Qwen Code](https://github.com/QwenLM/qwen-code)
- [Ghidra](https://github.com/NationalSecurityAgency/ghidra)
- [GhidraMCP (bethington)](https://github.com/bethington/ghidra-mcp)
- [radare2](https://github.com/radareorg/radare2) and [radare2-mcp](https://github.com/radareorg/radare2-mcp)
- [x64dbg](https://github.com/x64dbg/x64dbg) and [x64dbgMCP](https://github.com/Wasdubya/x64dbgMCP)
- [ida-pro-mcp](https://github.com/mrexodia/ida-pro-mcp) (IDA itself is not included)
- [Eclipse Temurin](https://adoptium.net) (Java)
- [Node.js](https://nodejs.org)
- [uv](https://github.com/astral-sh/uv)
