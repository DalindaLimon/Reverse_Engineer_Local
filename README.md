<img src="assets/icon.svg" alt="" width="72" align="right">

# Local LLM

**A local AI setup without the busywork.** Instead of downloading llama.cpp, a model, agents and reverse-engineering
tools one by one and wiring them together, run one installer. You get a web control panel that starts, stops and watches
all of it. Everything runs on your machine, and closing one window turns it all off.

```
Double-click "LLM Server"  →  model loads  →  panel opens at http://localhost:8079
Close the window           →  model, agents and tools stop, VRAM and RAM are freed
```

---

## Features

- **One switch, on and off.** `LLM Server.bat` is the only way anything starts. Closing its window stops the model, the agent
  web UIs and the headless Ghidra server. A Windows job object enforces this, so it holds even after a crash or a kill from Task Manager.
  Nothing starts with Windows and nothing keeps running in the background, which makes it a good fit for a PC you also game on.
- **Control panel** (one HTML page, works offline):
  - Start, restart and shut down the model; see live writing and reading speed, VRAM and RAM.
  - A **RAM limit slider** caps how much memory the AI may take and picks the context size to match.
  - A **model picker** scans any folder for GGUF models, including split ones, and switches between them with one click.
  - **Dashboards & tools:** one-click cards for the chat, both OpenCode agents, metrics, health, docs, Ghidra, x64dbg and a terminal.
  - Copy-ready connection details for other apps, the server log and a one-click health check.
  - **Colors, look and spacing** from a small button in the corner: 5 color themes × 3 looks × 3 spacings.
- **Coding agents:** [OpenCode](https://github.com/sst/opencode), in the browser or the terminal, and [Qwen Code](https://github.com/QwenLM/qwen-code).
  Both read, edit and run code in the project folder you choose.
- **Reverse engineering:** an OpenCode agent that drives **Ghidra** (headless, over MCP) and **radare2**. It can import a binary,
  decompile, follow cross-references, rename and comment. **x64dbg** comes with an MCP plugin too.
- **Self-contained:** everything installs inside the repository folder, including private copies of Node.js, Java, Python and uv.
  Nothing is added to the system PATH. To uninstall, delete the folder.
- **Private:** the panel and the model listen on `localhost` only. Sharing on your LAN is an opt-in checkbox and requires an API key.

## Quick start

1. **Get the code:** `git clone` this repository, or use **Code → Download ZIP** and unzip it. Put it on an SSD if you can,
   because the model reads part of itself from disk while it works.
2. **Install:** double-click **`Install.bat`**, choose the parts you want, and wait for the downloads (about 40 GB if you take everything, including the model).
3. **Run:** double-click **LLM Server** on the desktop. The panel opens when the model is ready, about 20–60 seconds later.

## Tested setup

This is what it was built and measured on. The default settings are tuned for it, but nothing here is a hard requirement.

| | Tested with |
|---|---|
| OS | Windows 11 (the installer uses `curl` and `tar`, built into Windows 10 1803+ and 11) |
| GPU | NVIDIA RTX 4070, 12 GB (CUDA 13.5 build of llama.cpp) |
| CPU | AMD Ryzen 7 7800X3D |
| RAM | 32 GB DDR5 |
| Disk | SATA SSD |
| Model | [Qwen4-35B-A3B](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), Unsloth UD-Q4_K_XL GGUF (36 GB) |

**Using other models:** any GGUF model works. Drop it into `models\` (or anywhere else), and the panel's **Models** card
finds it. Pick another folder by typing it in or with **Browse…**, then click **Use this**; while a model runs, the button
switches models directly. Split models and half-finished downloads are recognized. Install with `-NoModel` to skip the tested
model entirely. Other models run with general settings plus the sampling defaults stored in the GGUF; you can add per-model
flags in `config.ps1` (`$ModelProfiles`). The panel's speed estimates were measured with the model above, so for other
models it says "not measured"; `dev\memprobe.ps1` re-measures them for your setup.

### Speed on the tested setup

Qwen4-35B-A3B is a mixture-of-experts model: 35B parameters, about 3B active per token. On the setup above it runs split
across the 12 GB GPU and system RAM.

| RAM limit | Context | Writing | Reading prompts |
|---|---|---|---|
| no limit (~22 GB used) | 128k | ~43 tok/s | ~1,050 tok/s |
| 16 GB | 128k | ~39 tok/s | ~470 tok/s |
| 12 GB | 64k | ~33 tok/s | ~320 tok/s |
| 24 GB+ | 256k | ~23 tok/s | (slower: the bigger cache takes VRAM) |

The model's full 1M-token context is available from a red button in the panel. It is **experimental and untested**.

## Installer

`Install.bat` asks what you want:

| Part | Size | What |
|---|---|---|
| llama.cpp | ~1 GB | Always installed. Build `b13083`, tested with the flags in `config.ps1` |
| Model | 36 GB | The tested model (Qwen4-35B-A3B UD-Q4_K_XL) from Hugging Face, checked against the published file sizes. Skip it with `-NoModel` to bring your own |
| Coding agents | ~0.5 GB | Node.js (private copy), OpenCode, Qwen Code |
| RE tools | ~3 GB | Java 25, Ghidra 12.2 + GhidraMCP, radare2 + r2mcp, x64dbg + MCP plugin, Python + MCP bridges |
| Shortcuts | – | "LLM Server" on the desktop and in the Start menu, "LLM Guide" on the desktop |

It is **safe to run again**: finished parts are skipped and interrupted downloads resume. Re-run it after moving the folder, too.

For scripts or a silent install: `powershell -ExecutionPolicy Bypass -File install.ps1 [options]`

| Option | Effect |
|---|---|
| `-Yes` | Install everything without asking |
| `-NoModel` | Skip the model download (use your own, or copy the `.gguf` files in yourself) |
| `-NoAgents`, `-NoRE` | Skip the coding agents, or the reverse-engineering tools |
| `-NoShortcuts` | Don't create shortcuts |
| `-Update` | Update OpenCode, Qwen Code and the MCP bridges to their newest versions |
| `-LlamaTag b13100` | Use another llama.cpp build |

## Using it

| To… | Do this |
|---|---|
| Turn it on | Double-click **LLM Server** (or `LLM Server.bat`) |
| Turn it off | Close the *Local LLM* window, or press **Exit** in the panel |
| Chat with the model | The panel's **Chat** card, or http://127.0.0.1:8080 |
| Code with an agent | Type your project folder in the panel, then **Start** on **OpenCode · Coding** |
| Analyze a binary | **Start** the **Ghidra MCP server**, then **OpenCode · Reverse engineering** |
| Use the terminal | `Agent Shell.bat`: `opencode`, `opencode-re`, `qwen`, `ghidra-mcp`, `ghidra`, `x64dbg`, `r2` |
| Free RAM for a game | Move the RAM slider down, or close the window |
| Connect other apps | Any OpenAI-compatible client: base URL `http://127.0.0.1:8080/v1`, model = `$Alias` from `config.ps1` (default `qwen4-35b-a3b`), any key |

The server also speaks the Anthropic Messages API at `/v1/messages`.

> **Malware warning:** agents run commands on your PC. Analyze malware only inside a virtual machine.

## Documentation

- **[User guide](docs/guide.html):** every panel control, the RAM slider, the agents, RE workflows, LAN use and troubleshooting.
- **[Developer docs](docs/developer.html):** architecture, the panel's HTTP API, configuration, the RAM planner, how to add tools
  and MCP servers, recipes and known pitfalls.

Both are also served by the panel at `/guide` and `/dev`. On GitHub, download them to view them rendered.

## How it works

```
LLM Server.bat
 └─ panel.ps1  (PowerShell; holds a "kill on close" Windows job object)
     ├─ HTTP panel on localhost:8079  ──  panel.html + JSON API
     ├─ llama-server on :8080         ──  chat UI, OpenAI + Anthropic APIs   (in the job)
     ├─ OpenCode web UIs :4096 / :4097                                       (in the job)
     └─ headless Ghidra + GhidraMCP :8089                                    (in the job)
        Ghidra GUI, x64dbg and terminals are left out of the job so you never lose unsaved work.
```

The RAM limit is a hard Windows working-set cap on llama-server. The panel's slider maps it to a context tier;
moving within a tier applies instantly, and crossing to another tier restarts the model.

## Repository layout

| Path | What |
|---|---|
| `Install.bat`, `install.ps1` | The installer |
| `LLM Server.bat` | The launcher |
| `panel.ps1`, `panel.html` | The control panel: a PowerShell HTTP server and one self-contained HTML page |
| `config.ps1` | Model path, server flags, RAM/context tiers |
| `Agent Shell.bat`, `agents\` | Agent launchers and OpenCode configs |
| `docs\` | User guide and developer docs |
| `dev\` | `smoke-test.ps1`, `bench.ps1`, `memprobe.ps1` |
| `assets\icon.svg` | The panel's tab icon (the panel embeds it and recolors it to your theme) |

The model, llama.cpp and every downloaded tool are **not** in the repository. The installer fetches them, and `.gitignore`
keeps them, your `settings.json` and the LAN `api-key.txt` out of git.

## Development

After any change, close LLM Server and run:

```powershell
.\dev\smoke-test.ps1              # ~15 s, no GPU: pages, security rules, RAM planner, agents
.\dev\smoke-test.ps1 -WithModel   # ~2 min: also loads the model and checks that closing the panel kills it
```

`dev\bench.ps1` measures speed against a running model. `dev\memprobe.ps1` measures RAM, VRAM and speed at a given context and RAM limit.

## Credits

The installer downloads these from their official release pages. Each keeps its own license.

- [llama.cpp](https://github.com/ggml-org/llama.cpp)
- [Qwen4-35B-A3B GGUF by Unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF)
- [OpenCode](https://github.com/sst/opencode)
- [Qwen Code](https://github.com/QwenLM/qwen-code)
- [Ghidra](https://github.com/NationalSecurityAgency/ghidra)
- [GhidraMCP](https://github.com/bethington/ghidra-mcp)
- [radare2](https://github.com/radareorg/radare2), [radare2-mcp](https://github.com/radareorg/radare2-mcp)
- [x64dbg](https://github.com/x64dbg/x64dbg), [x64dbgMCP](https://github.com/Wasdubya/x64dbgMCP)
- [ida-pro-mcp](https://github.com/mrexodia/ida-pro-mcp) (IDA itself is not included)
- [Eclipse Temurin](https://adoptium.net)
- [Node.js](https://nodejs.org)
- [uv](https://github.com/astral-sh/uv)

## License

[GNU General Public License v3.0](LICENSE). The third-party software the installer downloads keeps its own licenses (see Credits).
