# SilFetch

**Your system, in motion.** A terminal system summary with rotating 3D logos, written in Silbón.

English · [Русский](README.ru.md)

<img width="892" height="406" alt="preview" src="https://github.com/user-attachments/assets/5ce40f92-3c05-45a7-9b14-4b2724d3a95f" />


SilFetch pairs information from your machine with one of **570 built-in logos**. On an interactive terminal, the logo rotates in 3D; press **q** or **Enter** to stop and leave the summary on screen.

## Install

On **Linux x86-64 with glibc 2.34 or newer**, including WSL:

```sh
curl -fsSL https://raw.githubusercontent.com/AdrescorGiti/SilFetch/main/install.sh | sh
silfetch
```

The installer needs `curl` or `wget` and downloads a prebuilt binary to `~/.local/bin/silfetch`. It does not require sudo or a compiler. If your shell cannot find the command, add the directory to your PATH:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

To choose another destination, download `install.sh` and run `SILFETCH_BINDIR=/path/to/bin sh install.sh`. To uninstall, remove the installed `silfetch` file.

Native macOS, Windows outside WSL, other CPU architectures and musl-based Linux are not currently supported. OS logos in the catalog do not imply platform support.

## Make it yours

```sh
silfetch                                  # animated system logo and summary
silfetch --logo CachyOS -s OS:Kernel:CPU:Memory
silfetch --logo OpenAI --logo-only
silfetch --logo Debian --static            # no animation
silfetch --logo Debian --frame-3d 35       # one 3D frame
silfetch --format json -s OS:CPU:Memory
silfetch --list-logos
silfetch --list-modules
silfetch --help
```

The catalog includes 544 artworks from Fastfetch 2.72.0, 25 AI lab and product emblems, and the Star of David. Logos are embedded in the executable; running SilFetch does not require Fastfetch or Python. AI emblems are visual adaptations, not service integrations.

Animation requires an interactive terminal and a monospace font with Braille characters. Redirected output and JSON do not animate. Color can be controlled with `--color always|never|auto` or `NO_COLOR=1`.

## Build from source

An Ascension Silbón compiler with `.sl` support is required. On Linux x86-64 with glibc:

```sh
git clone https://github.com/AdrescorGiti/SilFetch.git
cd SilFetch
./build.sh
./build/silfetch
```

Set `SILBONC=/path/to/silbonc` if the compiler is not in PATH. `./build.sh --install` builds and installs to `~/.local/bin`; `SILFETCH_BINDIR` changes the destination. `OPT_LEVEL` accepts 0–3.

SilFetch reads Linux system information from sources including `/proc` and `/sys`. Detection can vary in containers, SSH sessions and different desktop environments. JSONC profiles are supported via `-c profile.jsonc`; see the [Russian documentation](README.ru.md) for an example and format limitations.

## Credits

The project is licensed under the [MIT License](LICENSE). The embedded Fastfetch artwork is distributed under its own [MIT license](licenses/Fastfetch-MIT.txt); see [logo attribution](assets/LOGOS.md).
