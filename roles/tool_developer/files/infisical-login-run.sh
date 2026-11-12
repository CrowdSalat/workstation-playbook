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
# The credentials live in ~/.config/infisical/auth.env, written by hand and
# never touched by the playbook. The project and the environment live in
# ~/.config/infisical/project.env, which the playbook owns. The client id and
# the client secret are handed to the CLI through the environment, so they
# never appear in a command line, in the shell history, or in the repository.

# This file defines shell functions, so it has to be sourced: run as a script,
# the functions would go away with that shell and nothing would happen. Say so
# rather than appearing to do nothing.
#
# bash: BASH_SOURCE is the file being read, $0 is what was run.
# zsh: $0 becomes the sourced file, ZSH_ARGZERO keeps the original argv[0].
if [ -n "${BASH_SOURCE[0]:-}" ]; then
  if [ "${BASH_SOURCE[0]}" = "${0}" ]; then _infisical_sourced=0; else _infisical_sourced=1; fi
elif [ -n "${ZSH_ARGZERO:-}" ]; then
  if [ "${ZSH_ARGZERO}" = "${0}" ]; then _infisical_sourced=0; else _infisical_sourced=1; fi
else
  _infisical_sourced=1
fi

if [ "${_infisical_sourced}" -eq 0 ]; then
  printf '%s\n' "infisical-login-run.sh defines shell functions; source it instead of running it:" >&2
  printf '%s\n' "  . ${BASH_SOURCE[0]:-$0}" >&2
  exit 1
fi

unset _infisical_sourced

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

# Read a KEY=value setting from the first file that has it.
#
# The files are lists of KEY=value lines. The value is everything after the
# first '=', so a secret may contain '='. One layer of matching quotes is
# stripped. The files are parsed, not sourced, so a line can never run a
# command.
_infisical_setting() {
  local key="$1"
  shift

  local file line value

  for file in "$@"; do
    [ -f "${file}" ] || continue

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
  done

  return 1
}

# Write a KEY=value setting into the credentials file.
#
# The file is written through a temporary file and renamed into place, so a
# reader never sees a half-written file and the mode stays 0600. The value is
# written out as it is, so a secret may contain anything.
_infisical_set_setting() {
  local file="$1"
  local key="$2"
  local value="$3"
  local tmp line found

  [ -n "${value}" ] || return 1

  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  chmod 0600 "${tmp}" || { rm -f "${tmp}"; return 1; }

  found=0
  {
    if [ -f "${file}" ]; then
      while IFS= read -r line || [ -n "${line}" ]; do
        case "${line}" in
          "${key}"=*)
            printf '%s=%s\n' "${key}" "${value}"
            found=1
            ;;
          *) printf '%s\n' "${line}" ;;
        esac
      done <"${file}"
    fi
    [ "${found}" -eq 1 ] || printf '%s=%s\n' "${key}" "${value}"
  } >"${tmp}" || { rm -f "${tmp}"; return 1; }

  mv -f "${tmp}" "${file}" || { rm -f "${tmp}"; return 1; }
  chmod 0600 "${file}"
}

# Enter the machine identity credentials that are missing.
#
# This runs in the user's shell, so it is the one place that can ask for
# input: a playbook module has no terminal to read from. A credential that is
# already there is not asked for again.
infisical-setup() {
  local conf_dir="${INFISICAL_CONF_DIR:-${HOME}/.config/infisical}"
  local auth_file="${INFISICAL_AUTH_FILE:-${conf_dir}/auth.env}"
  local client_id client_secret

  if [ ! -t 0 ]; then
    printf 'infisical-setup: there is no terminal to read from; fill in %s by hand\n' \
      "${auth_file}" >&2
    return 1
  fi

  if [ -z "$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_ID "${auth_file}")" ]; then
    printf 'Infisical machine identity client id: '
    read -r client_id || client_id=""
    if [ -z "${client_id}" ]; then
      printf '\nthe client id is needed; nothing was written\n' >&2
      return 1
    fi
    _infisical_set_setting "${auth_file}" INFISICAL_UNIVERSAL_AUTH_CLIENT_ID "${client_id}" || return 1
  fi

  if [ -z "$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET "${auth_file}")" ]; then
    printf 'Infisical machine identity client secret: '
    read -rs client_secret || client_secret=""
    printf '\n'
    if [ -z "${client_secret}" ]; then
      printf 'the client secret is needed; nothing was written\n' >&2
      return 1
    fi
    _infisical_set_setting "${auth_file}" INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET "${client_secret}" || return 1
  fi

  printf 'Infisical machine identity credentials written to %s\n' "${auth_file}"
}

# Resolve a project slug to the project id.
#
# INFISICAL_PROJECT_ID is a project id: the API looks the project up by id
# and does not resolve a slug, while `secrets-manager projects get` takes
# either. A slug is therefore looked up here, and the result is cached, since
# the id of a project does not change.
_infisical_resolve_project() {
  local bin="$1"
  local token="$2"
  local value="$3"
  local cache="$4"
  local domain="$5"

  local cached_slug cached_id json id

  case "${value}" in
    *-*-*-*-*)
      printf '%s' "${value}"
      return 0
      ;;
  esac

  if [ -r "${cache}" ]; then
    read -r cached_slug cached_id <"${cache}" || true
    if [ "${cached_slug}" = "${value}" ] && [ -n "${cached_id}" ]; then
      printf '%s' "${cached_id}"
      return 0
    fi
  fi

  # The instance matters here: the token belongs to one instance, so a lookup
  # that went to the default instance would be rejected.
  json="$(INFISICAL_TOKEN="${token}" INFISICAL_DOMAIN="${domain}" \
    "${bin}" secrets-manager projects get "${value}" --output json --silent)" || return 1

  # The project object carries its own id ahead of the ids of its
  # environments, so the first id in the response is the project's.
  id="$(printf '%s' "${json}" |
    grep -oE '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}' |
    head -1)"
  [ -n "${id}" ] || return 1

  mkdir -p "$(dirname "${cache}")" 2>/dev/null || true
  (umask 077 && printf '%s %s\n' "${value}" "${id}" >"${cache}") 2>/dev/null || true

  printf '%s' "${id}"
}

infisical-login-run() {
  local conf_dir="${INFISICAL_CONF_DIR:-${HOME}/.config/infisical}"
  local auth_file="${INFISICAL_AUTH_FILE:-${conf_dir}/auth.env}"
  local instance_file="${INFISICAL_INSTANCE_FILE:-${conf_dir}/instance.env}"
  local cache_file="${INFISICAL_PROJECT_CACHE:-${HOME}/.cache/infisical/project-id}"
  local bin token client_id client_secret project environment domain project_id

  bin="$(_infisical_resolve_binary)" || {
    printf 'infisical-login-run: the infisical binary was not found\n' >&2
    return 1
  }

  if [ ! -f "${auth_file}" ]; then
    printf 'infisical-login-run: %s does not exist\n' "${auth_file}" >&2
    return 1
  fi

  _infisical_check_mode "${auth_file}" || return 1

  # The credentials file comes first, so a value set there overrides the one
  # the playbook manages.
  client_id="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_ID "${auth_file}" "${instance_file}")" || client_id=""
  client_secret="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET "${auth_file}" "${instance_file}")" || client_secret=""

  # Ask for what is missing and carry on. A credential that is already there
  # is never asked for again.
  if { [ -z "${client_id}" ] || [ -z "${client_secret}" ]; } && [ -t 0 ]; then
    infisical-setup || return 1
    client_id="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_ID "${auth_file}" "${instance_file}")" || client_id=""
    client_secret="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET "${auth_file}" "${instance_file}")" || client_secret=""
  fi

  # Check the values before calling out: three failed logins lock the machine
  # identity out for five minutes.
  if [ -z "${client_id}" ] || [ -z "${client_secret}" ]; then
    printf 'infisical-login-run: set INFISICAL_UNIVERSAL_AUTH_CLIENT_ID and INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET in %s\n' \
      "${auth_file}" >&2
    return 1
  fi

  project="$(_infisical_setting INFISICAL_PROJECT_ID "${auth_file}" "${instance_file}")" || project=""
  environment="$(_infisical_setting INFISICAL_ENVIRONMENT "${auth_file}" "${instance_file}")" || environment=""
  domain="$(_infisical_setting INFISICAL_DOMAIN "${auth_file}" "${instance_file}")" || domain=""

  if [ -z "${project}" ]; then
    printf 'infisical-login-run: set INFISICAL_PROJECT_ID in %s\n' "${instance_file}" >&2
    return 1
  fi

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

  project_id="$(_infisical_resolve_project "${bin}" "${token}" "${project}" "${cache_file}" "${domain}")" || {
    printf 'infisical-login-run: could not resolve the project "%s"; give its id in %s instead\n' \
      "${project}" "${instance_file}" >&2
    return 1
  }

  # The CLI reads these from the environment, so `infisical run` finds the
  # project and the environment without any extra flag.
  if [ "$#" -eq 0 ]; then
    export INFISICAL_TOKEN="${token}"
    export INFISICAL_PROJECT_ID="${project_id}"
    if [ -n "${environment}" ]; then export INFISICAL_ENVIRONMENT="${environment}"; fi
    if [ -n "${domain}" ]; then export INFISICAL_DOMAIN="${domain}"; fi
    return 0
  fi

  # One-shot: the token is handed to a single child process and goes away
  # with it, instead of sitting in the shell environment.
  (
    export INFISICAL_TOKEN="${token}"
    export INFISICAL_PROJECT_ID="${project_id}"
    if [ -n "${environment}" ]; then export INFISICAL_ENVIRONMENT="${environment}"; fi
    if [ -n "${domain}" ]; then export INFISICAL_DOMAIN="${domain}"; fi
    exec "${bin}" run "$@"
  )
}
