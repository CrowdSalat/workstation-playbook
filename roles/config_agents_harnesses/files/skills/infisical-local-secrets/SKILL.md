---
name: infisical-local-secrets
description: "Use when a command, a script, or an agent on this workstation needs a secret from Infisical - injecting secrets into a process, reading one value, or listing the secret names. Trigger keywords: secret, secrets, credential, credentials, password, api key, access key, token, infisical, vault, env, environment variable, local, workstation."
---

# Infisical secrets on the workstation

The machine identity lives on this host and its access token is already in the
environment of every interactive shell, so the plain Infisical CLI is all that
is needed.

## Use

- `infisical run -- <command>` - the project's secrets become the command's
  environment variables.
- `infisical secrets-manager secrets get NAME --plain --silent` - read one
  value.
- `infisical secrets-manager secrets export --format json | jq -r '.[].key'` -
  the names, never the values.

`--format`, not `--output`: `--output` belongs to `secrets get`. The export is
not recursive - use `--path` for a folder, or `secrets get --recursive` to walk
the tree.

## Where it comes from

- `~/.config/infisical/auth.env` - the client id and the client secret (0600,
  entered by the user).
- `~/.config/infisical/instance.env` - the instance, the project, the
  environment.
- `~/.cache/infisical/token` - the access token, cached and refreshed when it
  expires.

## Rules

- Never put a value in a command line; `ps` is world-readable.
- Never print a value into your output, a log, or a commit.
- Never write a value into a tracked file - inject it at runtime instead.
- Verify by names only.
- If the token is missing, the credentials in `auth.env` are empty and the user
  has to run `infisical-setup`. Do not look for the credentials anywhere else.

## Not for services

A systemd unit or a Quadlet fetches its own secrets when it starts - see the
`infisical-remote-secrets` skill.
