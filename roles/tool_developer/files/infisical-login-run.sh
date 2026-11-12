# Infisical machine identity helper for the workstation.
#
# Sourced from the interactive shell rc files. Defines one function:
#
#   infisical-login-run                Log in as the machine identity and export
#                                      INFISICAL_TOKEN for the current shell.
#   infisical-login-run -- <command>   Log in and run <command> with the secrets
#                                      of the project injected. The token stays
#                                      in the child process environment.
#
# The credentials live in one file, ~/.config/infisical/auth.env, written by
# hand and never touched by the playbook. The client id and the client secret
# are handed to the CLI through the environment, so they never appear in a
# command line, in the shell history, or in the repository.

# Resolve the infisical binary.
#
# A clean environment (cron, a daemon, a non-interactive exec) has neither the
# mise activation nor the shims on PATH, so fall back to the mise install path.
# `command -v` also reports shell functions and aliases by name, so only a
# result that looks like a path is accepted.
_infisical_resolve_binary() {
  local candidate

  if [ -n "${INFISICAL_BIN:-}" ]; then
    printf '%s\n' "${INFISICAL_BIN}"
    return 0
  fi

  candidate="$(command -v infisical 2>/dev/null || true)"
  case "${candidate}" in
    */*)
      printf '%s\n' "${candidate}"
      return 0
      ;;
  esac

  for candidate in \
    "${HOME}/.local/share/mise/installs/infisical/latest/infisical" \
    "${HOME}"/.local/share/mise/installs/infisical/*/infisical; do
    if [ -x "${candidate}" ]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done

  return 1
}

# Refuse to use a credentials file that anyone else can read.
#
# The mode is checked; the values are never printed. An unreadable mode is
# not a reason to block, because that would depend on the filesystem.
_infisical_check_mode() {
  local file="$1"
  local mode

  mode="$(stat -c '%a' "${file}" 2>/dev/null || stat -f '%Lp' "${file}" 2>/dev/null || true)"

  case "${mode}" in
    '' | *[!0-7]*) return 0 ;;
  esac

  if [ "$(( 8#${mode} % 64 ))" -ne 0 ]; then
    printf 'infisical-login-run: %s is group- or world-accessible (mode %s); it must be mode 0600\n' \
      "${file}" "${mode}" >&2
    return 1
  fi

  return 0
}

# Read a KEY=value setting from the auth file.
#
# The file is a list of KEY=value lines. The value is everything after the
# first '=', so a secret may contain '='. One layer of matching quotes is
# stripped. The file is parsed, not sourced, so a line can never run a command.
_infisical_setting() {
  local key="$1"
  local file="$2"
  local line value

  [ -f "${file}" ] || return 1

  while IFS= read -r line || [ -n "${line}" ]; do
    case "${line}" in
      "${key}"=*)
        value="${line#"${key}"=}"
        case "${value}" in
          \"*\") value="${value#\"}"; value="${value%\"}" ;;
          \'*\') value="${value#\'}"; value="${value%\'}" ;;
        esac
        printf '%s' "${value}"
        return 0
        ;;
    esac
  done <"${file}"

  return 1
}

infisical-login-run() {
  local auth_file="${INFISICAL_AUTH_FILE:-${HOME}/.config/infisical/auth.env}"
  local bin token client_id client_secret project_id environment domain

  bin="$(_infisical_resolve_binary)" || {
    printf 'infisical-login-run: the infisical binary was not found\n' >&2
    return 1
  }

  if [ ! -f "${auth_file}" ]; then
    printf 'infisical-login-run: %s does not exist\n' "${auth_file}" >&2
    return 1
  fi

  _infisical_check_mode "${auth_file}" || return 1

  client_id="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_ID "${auth_file}")" || client_id=""
  client_secret="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET "${auth_file}")" || client_secret=""

  # Check the values before calling out: three failed logins lock the machine
  # identity out for five minutes.
  if [ -z "${client_id}" ] || [ -z "${client_secret}" ]; then
    printf 'infisical-login-run: set INFISICAL_UNIVERSAL_AUTH_CLIENT_ID and INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET in %s\n' \
      "${auth_file}" >&2
    return 1
  fi

  project_id="$(_infisical_setting INFISICAL_PROJECT_ID "${auth_file}")" || project_id=""
  environment="$(_infisical_setting INFISICAL_ENVIRONMENT "${auth_file}")" || environment=""
  domain="$(_infisical_setting INFISICAL_DOMAIN "${auth_file}")" || domain=""

  # Universal auth: the client id and the client secret are long-lived, the
  # access token they buy is short-lived, so the token is minted fresh on every
  # call and never stored. --plain prints the token and nothing else, and
  # returns before the CLI would write a login profile, so no session ends up
  # on disk.
  token="$(
    INFISICAL_UNIVERSAL_AUTH_CLIENT_ID="${client_id}" \
      INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET="${client_secret}" \
      INFISICAL_DOMAIN="${domain}" \
      "${bin}" login --method=universal-auth --silent --plain
  )" || return 1

  if [ -z "${token}" ]; then
    printf 'infisical-login-run: authentication returned no token\n' >&2
    return 1
  fi

  # The CLI reads these from the environment, so `infisical run` finds the
  # project and the environment without any extra flag.
  if [ "$#" -eq 0 ]; then
    export INFISICAL_TOKEN="${token}"
    if [ -n "${project_id}" ]; then export INFISICAL_PROJECT_ID="${project_id}"; fi
    if [ -n "${environment}" ]; then export INFISICAL_ENVIRONMENT="${environment}"; fi
    if [ -n "${domain}" ]; then export INFISICAL_DOMAIN="${domain}"; fi
    return 0
  fi

  # One-shot: the token is handed to a single child process and goes away
  # with it, instead of sitting in the shell environment.
  (
    export INFISICAL_TOKEN="${token}"
    if [ -n "${project_id}" ]; then export INFISICAL_PROJECT_ID="${project_id}"; fi
    if [ -n "${environment}" ]; then export INFISICAL_ENVIRONMENT="${environment}"; fi
    if [ -n "${domain}" ]; then export INFISICAL_DOMAIN="${domain}"; fi
    exec "${bin}" run "$@"
  )
}
