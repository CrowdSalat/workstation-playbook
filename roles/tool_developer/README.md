# tool_developer

Standalone mise bootstrap role: installs mise, wires shell integration, and
manages a static global `files/config.toml`. Deliberately does **not** delegate
to a `package_manager_*` role; it is the self-contained mise setup.

## Role behavior

- Installs `mise` to `~/.local/bin` (`curl https://mise.run | sh`) if missing.
- Adds `eval "$(~/.local/bin/mise activate <shell>)"` to each interactive rc file
  (`.bashrc`, `.zshrc`) — the PATH solution.
- Adds `eval "$(~/.local/bin/mise activate <shell> --shims)"` to each profile
  file (`.bash_profile`, `.zprofile`) — non-interactive/login coverage.
- Deploys the global config (`~/.config/mise/config.toml`) from a static
  `files/config.toml` dump, then runs `mise upgrade` (installs missing tools
  and upgrades installed ones within their configured range). Set
  `tool_developer_mise_upgrade: false` for install-only behavior.
- Postinstall (`tasks/postinstall-opencode.yml`): deploys
  `files/opencode.json` to `~/.config/opencode/opencode.json`. The directory
  also doubles as the opencode detector for `config_agents_harnesses`.
  `opencode` comes from the v2 channel via the npm backend entry
  `"npm:@opencode/cli"` in `files/config.toml`, with `allow_builds`
  restricted to that package (its postinstall downloads the native binary).
  Note: the v1 line (`opencode-ai`, GitHub releases) is still `latest` on npm
  as 1.x; do not switch back to the aqua `opencode` entry.
- Postinstall (`tasks/postinstall-gh.yml`): generates `gh` bash/zsh
  completions via `mise exec` into `~/.local/share/bash-completion/completions`
  and `~/.zfunc`, and enables them in zsh rc files.
- Go toolchain (`go`, `make`) and the Go tools (`gopls`, `goimports` via the
  `go:` backend; `golangci-lint` as a registry binary) come from
  `files/config.toml`. Tools installed with `go install` used to land in
  `~/go/bin` (off PATH, recompiled every run); the mise `go:` backend puts
  them on shims instead.
- Postinstall (`tasks/postinstall-pi.yml`): pi comes from the aqua registry
  (`pi = "latest"`, native binary, no Node needed). It ensures `~/.pi/agent`
  (the pi detector for `config_agents_harnesses`) and installs the extensions
  listed in `tool_developer_pi_extensions`.
- Postinstall (`tasks/postinstall-infisical.yml`): configures the Infisical
  machine identity. `infisical` comes from mise (`infisical = "latest"` in
  `files/config.toml`); this task owns everything else.

## Infisical machine identity

Two files under `~/.config/infisical`, with one owner each:

```
~/.config/infisical/auth.env      client id and client secret - entered by the user
~/.config/infisical/instance.env   instance, project, environment - owned by the playbook
```

`auth.env` is created once and never overwritten, so the client secret is
never a play variable, never in the repository, and never on a command line.
`instance.env` is rewritten on every run from the role variables.

```
~/.local/libexec/infisical-login-run.sh   the shell helper
```

The rc files get one line that sources the helper, which defines:

```bash
infisical-setup                 # ask for the credentials that are missing
infisical-login-run              # log in, export INFISICAL_TOKEN
infisical-login-run -- <command> # log in and run <command> with the secrets injected
```

The helper is sourced, not run: it defines functions, so running it as a
script would define them in a shell that then exits. It says so if you try:

```console
$ ~/.local/libexec/infisical-login-run.sh
infisical-login-run.sh defines shell functions; source it instead of running it:
  . /home/user/.local/libexec/infisical-login-run.sh
```

Every interactive shell already sources it, so `infisical-login-run` is
there without any sourcing of your own. To pick it up in a shell that is
already open, source the rc file or the helper by hand.

The playbook cannot ask for the credentials itself: ansible-core has no module
that reads from a terminal (`pause` explicitly does not return user input).
The prompt lives in the shell helper instead, which is the one place with a
terminal. `infisical-setup` asks for the client id and the client secret and
writes them to `auth.env`; `infisical-login-run` asks for whatever is still
missing the first time it runs. A credential that is already there is never
asked for again, so a re-run does not stop on a prompt.

`infisical-login-run` hands the credentials to the CLI through
`INFISICAL_UNIVERSAL_AUTH_CLIENT_ID` and `INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET`
rather than through `--client-id`/`--client-secret`, so they never appear in
`ps` output. The access token it mints lives in the shell environment in the
first form, and only in the child process environment in the second.

The auth file is parsed, not sourced, so a line in it can never run a
command, and it is refused outright when it is group- or world-readable.

Notes:

- `INFISICAL_DOMAIN` is the base URL of the instance, not the API path: the
  CLI appends `/api` itself. EU Cloud is `https://eu.infisical.com`, US Cloud
  is `https://app.infisical.com`. Every call the helper makes carries it,
  including the project lookup, because a token belongs to one instance and
  would be rejected by another.
- `INFISICAL_PROJECT_ID` may be a slug or an id. The API looks a project up
  by id and does not resolve a slug, so the helper resolves a slug with
  `secrets-manager projects get` and caches the result in
  `~/.cache/infisical/project-id`. The id of a project does not change, so
  that costs one extra call, once.
- The environment is a slug, not a display name.
- The client id and the client secret are long-lived; the access token they
  buy is short-lived and is minted fresh on every call, so nothing has to be
  restarted when a token expires.
- Three failed logins lock a machine identity out for five minutes, which is
  why the helper checks that both values are set before it calls out.
- One machine identity per host is the rule.
- Rotating the client secret: change it in Infisical, change it in
  `auth.env`, and the next `infisical-login-run` picks it up.
- A clean environment (cron, a daemon) has no mise activation on `PATH`; the
  helper falls back to the mise install path.
- Without a terminal the helper says which file to fill in rather than
  waiting for input that will never come.

## Variables

| Variable                       | Default                                     | Description                           |
| ------------------------------ | ------------------------------------------- | ------------------------------------- |
| `tool_developer_home`          | `{{ ansible_facts['env']['HOME'] }}`        | Home to wire shell files under.       |
| `tool_developer_mise_upgrade`  | `true`                                      | Upgrade installed tools on each run.  |
| `tool_developer_pi_extensions` | `[npm:@ssweens/pi-vertex, npm:pi-lmstudio]` | Extensions installed by `pi install`. |

Infisical machine identity:

| Variable                               | Default                                     | Description                              |
| -------------------------------------- | ------------------------------------------- | ---------------------------------------- |
| `tool_developer_infisical_dir`         | `{{ tool_developer_home }}/.config/infisical` | Where the Infisical files live.          |
| `tool_developer_infisical_domain`      | `https://eu.infisical.com`                 | Base URL of the Infisical instance.      |
| `tool_developer_infisical_project`     | `f34cad46-f68d-4652-b79d-f5e6a7bf17f6`    | Project slug or id to read secrets from.  |
| `tool_developer_infisical_environment` | `dev`                                       | Environment slug to read secrets from.    |
| `tool_developer_libexec_dir`           | `{{ tool_developer_home }}/.local/libexec`  | Where the shell helper is installed.      |

## The mise integration model (gist of the design discussion)

mise has three tiers, and it matters which context you are in:

| Context | Shell init used | How tools resolve |
| --- | --- | --- |
| Interactive terminal (`bash -i`) | `.bashrc` → `mise activate` | prompt-driven PATH update by mise |
| Login / non-interactive-login (`bash -lc`) | `.bash_profile` → `mise activate --shims` | **shims** (resolve per `PWD` on every call) |
| Script child of an activated shell (`bash -c`) | none | inherits PATH from the parent (works, but not a contract) |
| Clean non-interactive (`bash -c` w/ empty env — cron, systemd, some daemons) | none | **nothing** — neither `mise` nor shims on PATH |

Key facts learned empirically and from mise docs:

- `mise activate` only updates PATH **when the prompt is drawn**, so it is
  useless where no prompt exists. That is why `activate` goes in rc files and
  `activate --shims` in profile files — this role implements exactly that split.
- A bare `env -i bash -c 'bat --version'` fails (rc 127): cron/systemd-style
  exec does **not** read `.bash_profile`/`.bashrc`, so login shims don't apply.
- Shims are the right tool for non-interactive exec environments (CI, IDEs,
  editors); they are symlinks into the mise binary and resolve by `PWD` every
  call. mise's docs recommend them for CI (`<shims> >> $GITHUB_PATH`).

### cron

Crontab runs `/bin/sh -c "<cmd>"` with a near-empty env and no rc/profile
sourcing. Wrap commands explicitly:

```bash
$HOME/.local/bin/mise exec -- <command>
```

or export the shims dir in the wrapper/crontab PATH.

### systemd (user units)

systemd `execve`s the binary directly — no shell, no profiles. If tools come
from mise, state the PATH in the unit explicitly:

```ini
Environment=PATH=/home/<user>/.local/bin:/usr/local/bin:/usr/bin:/bin:/home/<user>/.local/share/mise/shims
ExecStart=/home/<user>/.local/bin/mise exec -- <command>
```

mise can also *declare* user units in config under `[bootstrap.linux.systemd.units]`
and converge them with `mise bootstrap linux systemd-units apply` (user-only,
`systemctl --user`, `~` expansion in `exec_start`, but still needs an explicit
`environment` because systemd sources nothing).

### Agent harnesses (opencode / claude / pi, shells via `bash -c`)

Works today because the harness is **spawned from an interactive shell** and
inherits its activated PATH. If an agent were ever daemonized (systemd, launchd,
editor service) with a clean env, its `bash -c` children would find nothing; the
fix is to export shims (+ `~/.local/bin`) in the harness's own environment, the
same pattern as CI.

## Notes / caveats

- **Known gap:** a process started with a clean environment (`env -i bash -c`,
  cron, systemd user units, daemonized agent harnesses) reads no rc or profile
  file, so neither `mise` nor the shims are on `PATH`. This role does not close
  that gap; use the per-context recipes above or `mise exec`. Closing it
  properly means the launcher supplies the shims/`~/.local/bin` PATH (or
  `BASH_ENV`), which a future role change can wire for the contexts that
  support it.
- `mise upgrade` respects `minimum_release_age` (24h by default), so a release
  published within that window is skipped until it is old enough. Replaced
  versions are kept for `upgrade.prune_after` (24h by default) before being
  pruned.
- The global config is a static dump; manual `mise use -g` writes are
  overwritten on the next run. Edit `files/config.toml` instead.
- Interactive shells keep shims on PATH as an auto-install fallback behind the
  tool paths (`not_found_auto_install` default).

## Troubleshooting

### `mise ERROR No version is set for shim: <tool>`

The tool is installed and reachable (the shim fired), but **no version is
configured for the context the shim ran in**. Shims resolve by walking up from
their `PWD`, so this error means no `mise.toml` in the current directory
hierarchy declares the tool — and no global default exists either. Reported by
agent harnesses as "tool not found"; it is a config problem, not a missing
binary.

Fixes, by intent:

- **Project-scoped:** declare it in the project's `mise.toml` (`[tools]
  golangci-lint = "2.13.2"`) and run from inside that directory — the agent
  must exec with cwd under the project, not a temp dir or the repo root.
- **Global default:** add it to `roles/tool_developer/files/config.toml` so the
  playbook owns it. A bare `mise use -g <tool>@<ver>` works but is overwritten
  on the next run.
- **Ad-hoc:** `mise exec -- <tool> ...` when the cwd can't be guaranteed.