---
name: infisical-remote-secrets
description: "Use when a service on a remote Linux host (systemd unit, podman Quadlet, Ansible-managed server) or on the local workstation needs a secret that is not in the repository - adding, wiring, rotating or revoking it. Trigger keywords: secret, secrets, credential, credentials, password, api key, access key, token, infisical, vault, env file, environment file, systemd credential, quadlet, rotate secret."
---

# Infisical secrets for remote services

The control node never holds the value. The **target host** fetches it from Infisical when the service starts, and only the *names* are ever written down in a repository.

## Ask first

These answers change the design, and neither the repository nor the host can tell you them. Use the question tool.

1. **Does the Infisical folder for this app already exist, and at what path?** One folder per app, flat inside it. If it does not exist, ask the user to create it and the secrets in it — do not create them yourself unless asked.
2. **Which secret NAMES does the service expect?** Names, never values. The names must be identical in Infisical and in the service's environment.
3. **Is there already a machine identity for this host, or should one be created?** Universal auth. An identity is bound to a host, so one per host is the rule.
4. **Has the identity's client secret already been written on the host?** Root-only file, out of band. The agent never writes it and never reads it.
5. **Rotation policy — on every deploy, or only on request?** A secret change is invisible to a deploy, so this has to be an explicit step.

Then **read the repository's own implementation first**. It is the source of truth; this skill is the procedure around it.

## The pattern

1. **Folder per app, flat inside it.** The export is **not recursive**: a secret must sit directly in the app's folder, not in a subfolder of it.
2. **Machine identity, universal auth.** The client id and secret are long-lived; the access token they buy is short-lived and is fetched fresh at every start. The client id and secret go into a root-only file on the host, written by hand, out of band — they are never in the repository, the control node, a command line, or a play's variables.
3. **Wire the app by name only.** The unit names the secrets; the values are fetched at start.
4. **Add an explicit rotation step.** Restarting the unit re-runs the fetch. A deploy that sees no diff will not rotate anything.
5. **Verify by names only.** Check that the service's environment carries the names. Never print, log or assert a value.

## Shape A — a systemd service

```ini
[Service]
# systemd re-reads EnvironmentFile= before every Exec* command, so the file
# that ExecStartPre writes is picked up by ExecStart even though it did not
# exist when the unit started.  The leading "-" means "ignore if missing".
EnvironmentFile=-%t/<app>.env

ExecStartPre=/usr/local/libexec/infisical-export --domain <url> --auth-file /etc/infisical/auth.env --project-id <id> --environment <slug> --path /<app> --keys NAME1,NAME2 --out %t/<app>.env
ExecStart=<the service>
ExecStartPost=-/usr/bin/rm -f %t/<app>.env
ExecStopPost=-/usr/bin/rm -f %t/<app>.env
```

`%t` is `/run` for a system unit (a tmpfs) and `$XDG_RUNTIME_DIR` for a user unit, so the file lives in RAM and disappears on reboot. The file is removed as soon as the service is up; the service keeps its own copy in its environment for as long as it runs.

## Shape B — a podman Quadlet

The Quadlet declares the **names** in `[Container]`, and the values arrive through `[Service]`:

```ini
[Container]
# The bare name - no "=value" - is what makes Quadlet emit "--env NAME".
# podman takes the value from its OWN environment, which is the unit's
# environment, and that is where the EnvironmentFile= below puts it.
Environment=NAME1
Environment=NAME2

[Service]
EnvironmentFile=-%t/<app>.env
ExecStartPre=... --out %t/<app>.env
ExecStartPost=-/usr/bin/rm -f %t/<app>.env
ExecStopPost=-/usr/bin/rm -f %t/<app>.env
```

The generated command line is `podman run ... --env NAME1 --env NAME2 <image>` — names only, no values. `EnvironmentFile=` in `[Container]` is a **different** directive (it becomes podman's `--env-file`); keep the secrets file in `[Service]`.

## Shape C — the local workstation

Same pattern, different plumbing. The workstation is interactive, so the token is handed to a **process** rather than written into a unit file.

- **The CLI is a mise-managed tool.** A clean environment (cron, a daemon, a non-interactive exec) has neither the mise activation nor the shims on `PATH` — resolve the binary with a fallback to the mise install path, or the fetch fails only where nobody is watching.
- **Credentials are separate files under `~/.config/infisical/`** — `client-id`, `client-secret`, `project-id`, `environment`, `domain` — each 0600, the directory 0700. Separate files beat one env file: a value can be replaced without touching the others, and a placeholders file can be shipped and filled in by hand.
- **The credentials go through the environment, never the command line.** The CLI reads `INFISICAL_UNIVERSAL_AUTH_CLIENT_ID` / `_SECRET` itself, so nothing sensitive reaches `ps`.
- **Two modes.** Export the token into the current shell (`infisical-login-run`), or run a single command with the secrets injected (`infisical-login-run -- <command>`), where the token is handed to one child process and goes away with it. Prefer the one-shot: a token left in an interactive shell outlives the thing that needed it.
- **Check the credential files locally before calling out** — see the lockout invariant below.

## Invariants

Each of these has bitten; treat them as fixed.

- **Three failed universal-auth logins lock the machine identity for five minutes.** The CLI retries a failed request four times with backoff, so one bad credential is four login attempts — it locks the identity, and the next run fails too, for five minutes. Validate the credential files locally (non-empty, right file) before making the call.
- **Never put a secret in a command line.** `ps` and `/proc/<pid>/cmdline` are world-readable. The Infisical CLI reads the client id and secret from the environment (`INFISICAL_UNIVERSAL_AUTH_CLIENT_ID` / `_SECRET`) for exactly this reason.
- **Never `cat` a credentials file.** `stat` it and check its mode and ownership instead. The value never needs to be read by the agent.
- **systemd expands `$VAR` in an `Exec*` line before the shell sees it.** An inline `--client-id=$INFISICAL_CLIENT_ID` is expanded by systemd from the *unit's* environment, where the credential does not exist yet, and the login runs with an empty client id. Put the logic in a script file with no `$` in the unit.
- **systemd re-reads `EnvironmentFile=` before every `Exec*` command.** That is what makes "fetch in ExecStartPre, consume in ExecStart" work.
- **podman's `--env-file` parser does not strip quotes; systemd's `EnvironmentFile=` parser does.** Infisical's dotenv output is single-quoted, so feeding it to podman directly delivers the quotes to the container. Generate the file in systemd's own syntax from the JSON output instead.
- **`StartLimit*` belongs in `[Unit]`, not `[Service]`** — systemd ignores it in `[Service]` ("Unknown key name").
- **The environment is identified by SLUG, not display name.** Infisical's request field is `environmentSlug`; the CLI passes `--env` straight through.
- **A secret value containing a newline cannot survive an `EnvironmentFile=`.** One variable per line. Infisical encodes multi-line secrets as a literal `\n`; the application has to decode it.
- **A secret value containing a single quote is mangled** if the file is written in Infisical's dotenv format. Write the file yourself with proper escaping.

## Verify without leaking

Assert that the service's environment carries the **names**:

```sh
podman inspect --format '{{range .Config.Env}}{{index (split . "=") 0}} {{end}}' <container>
```

That prints names only. Anything that would put a value into a play's output or a log is a leak — pipe the value away on the host, or ask the helper to print only names.

## Rotation and revocation

- **Rotate in Infisical, then restart the unit.** The restart re-runs the fetch; a deploy that sees no diff will not do it for you.
- **Suspected leak:** revoke the credential in Infisical first (that is what makes the leaked value useless), then rotate, then restart. Removing the value from the store without revoking the credential leaves the leaked copy working.
- **Credential rotated:** the client secret changes on the host too — write the new one into the credentials file, then restart.

## Where the implementations live

- **`~/ws/crowdsalat/homelab/oracle-vls`** — systemd + podman Quadlet, Ansible-managed, on the OCI boxes. `roles/infisical/` (the pinned CLI, the export helper, the fail-closed checks), `vars/infisical.yml` (instance, project id, environment slug), the app's `app_infisical` block (folder path + secret names), `operations.md` § *Secrets (Infisical)* for the runbook. The reusable piece is `roles/infisical/files/infisical-export.sh`: it logs in, exports the requested names, writes a systemd-safe file atomically with mode 0600, and refuses a credentials file that is group- or world-readable.
- **`~/ws/crowdsalat/workstation-playbook`** — the local workstation. `roles/tool_developer/` owns the mise-installed CLI and the machine identity setup: its `tasks/postinstall-infisical.yml` writes the credential files under `~/.config/infisical/`, and its `files/` holds the interactive helper — find the one that defines `infisical-login-run` (the file names there have been in flux).

Read whichever one is closer to the target and adapt it — do not write a third implementation of the same thing.
