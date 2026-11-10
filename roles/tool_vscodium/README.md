# VSCodium Role

Installs and configures VSCodium with Microsoft VS Marketplace support.

## What This Role Does

1. **Installs VSCodium**
   - Linux: via Flatpak
   - macOS: via Homebrew cask

2. **Enables Microsoft VS Marketplace**
   - Configures `product.json` to use Microsoft's extension marketplace
   - Allows installing extensions directly from the VSCodium UI
   - No more manual VSIX downloads or Open VSX limitations

3. **Manages Settings** (optional)
   - Copies `files/settings.json` to VSCodium config directory
   - Controlled by `tool_vscodium_manage_settings` (default: true)
   - **Warning**: Will overwrite manual changes when enabled

4. **Installs Extensions**
   - Extensions listed in `tool_vscodium_extensions`
   - Simple format: just use the extension ID from marketplace
   - Example: `jetbrains.kotlin`, `ms-python.python`

5. **Adds Shell Aliases**
   - `code` and `codium` commands to launch VSCodium from terminal

## Configuration

### Variables (in `defaults/main.yml`)

```yaml
# Manage settings.json via Ansible (will overwrite manual changes)
tool_vscodium_manage_settings: true

# Integrated terminal environment for the Linux (Flatpak) build:
#   auto    - toolbox container when the toolbox layer is active, host shell otherwise
#   host    - always spawn a host shell outside the flatpak sandbox
#   toolbox - always spawn a toolbox container outside the flatpak sandbox
#   sandbox - keep the sandboxed shell
tool_vscodium_terminal_mode: auto

# Extensions to install from Microsoft VS Marketplace
tool_vscodium_extensions:
  - stuart.unique-window-colors
  - jetbrains.kotlin
  - timheuer.pfx-view
```

### Settings File

`templates/settings.json.j2` is rendered into the VSCodium config directory.
Manual edits to `settings.json` are overwritten on the next playbook run
(if `tool_vscodium_manage_settings: true`).

### Integrated terminal (Linux / Flatpak)

The Flatpak build starts its integrated terminal inside the sandbox, where
`PATH` is limited to `/app/bin:/usr/bin` — no starship, no `mise` shims, no
`oci`, no host sockets. `tool_vscodium_terminal_mode` selects the terminal
profile:

| Mode       | Profile                 | Spawn                                            |
| ---------- | ----------------------- | ------------------------------------------------ |
| `auto`     | toolbox if enabled, else host | `flatpak-spawn --host ...`                |
| `host`     | `Host (flatpak-spawn)`  | `flatpak-spawn --host ... bash`                  |
| `toolbox`  | `Toolbox (host-spawn)`  | `flatpak-spawn --host toolbox run <name> bash`   |
| `sandbox`  | `bash`                  | default sandboxed shell                          |

`flatpak-spawn --host` runs on the host, so the terminal inherits the host
login session environment (host `PATH`, `XDG_RUNTIME_DIR`, `DOCKER_HOST`).
It does **not** inherit the calling environment, so `TERM`, `TERM_PROGRAM`,
and `COLORTERM` are passed explicitly. The host shell is interactive (the pty
is forwarded), so `~/.bashrc` — and therefore the starship prompt — is sourced.

Both `terminal.integrated.defaultProfile.linux` and
`terminal.integrated.automationProfile.linux` are set, so tasks and other
automation also run outside the sandbox.

Requires the `org.freedesktop.Flatpak` session bus permission; the upstream
`com.vscodium.codium` Flatpak already grants it.

## Extension Management

**Recommended workflow:**

1. **Install extensions via UI** - Browse Microsoft Marketplace in VSCodium and install
2. **Pin important ones in Ansible** - Add to `tool_vscodium_extensions` if you want them reinstalled automatically
3. **Keep the list minimal** - Only automate extensions you truly need on every setup

The Ansible extension list ensures baseline extensions are present, but you can freely install/remove others via the UI.

## Platform-Specific Behavior

### Linux (Flatpak)
- Config: `~/.var/app/com.vscodium.codium/config/VSCodium/User/`
  (Flatpak redirects `XDG_CONFIG_HOME` to the app instance directory, so the
  app ignores `~/.config/VSCodium/`)
- Product.json: `<flatpak install location>/files/share/codium/resources/app/product.json`
  (the gallery is merged into the bundled file; the app reads `product.json`
  from its installation, not from the user config directory)

A `flatpak update` replaces the installation directory and therefore reverts
the marketplace patch. The role re-applies it on every run.

### macOS (Homebrew)
- Config: `~/Library/Application Support/VSCodium/User/`
- Product.json: `/Applications/VSCodium.app/Contents/Resources/app/product.json`

## Changes from Previous Version

- **Removed complex extension installation** - No more marketplace/url mapping formats
- **Simplified to extension IDs only** - Just use the ID from VS Marketplace
- **Moved constants to tasks** - Only user-relevant variables in defaults
- **Settings via file copy** - No more JSON merging complexity
- **Enabled Microsoft Marketplace** - Install any extension via UI or Ansible
