# Infisical access token for this workstation.
#
# The client id and the client secret live in ~/.config/infisical/auth.env,
# entered by the user. The instance, the project and the environment live in
# ~/.config/infisical/instance.env, which the playbook owns.
#
# The token is cached in ~/.cache/infisical/token and refreshed when it
# expires. It is short-lived, so it is minted rather than stored anywhere
# else, and it reaches the CLI through the environment, never a command line.
#
# Once the token is in the environment, the plain Infisical CLI is all that
# is needed:
#
#   infisical run -- <command>
#   infisical secrets-manager secrets get NAME --plain --silent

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
  printf '%s\n' "infisical.sh defines shell functions; source it instead of running it:" >&2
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

# The expiry of a JWT, from its exp claim.
#
# The token is a JWT, so its lifetime is read from the token rather than asked
# for: no second API call, and no assumption about the identity's token TTL.
_infisical_jwt_exp() {
  local token="$1"
  local segment padding payload

  segment="$(printf '%s' "${token}" | cut -d. -f2)"
  [ -n "${segment}" ] || return 1

  # base64url without padding, so pad it back before decoding.
  padding=$(( (4 - ${#segment} % 4) % 4 ))
  payload="$(printf '%s%s' "${segment}" "$(printf '=%.0s' $(seq 1 ${padding} 2>/dev/null))" |
    tr '_-' '/+')"

  # -d is GNU and BSD, -D is BSD only.
  printf '%s' "${payload}" | base64 -d 2>/dev/null ||
    printf '%s' "${payload}" | base64 -D 2>/dev/null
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

# Provide the Infisical access token in the environment.
#
# The token is cached and only minted when the cached one is missing or
# expired, so a shell start costs a file read and nothing else. A failure is
# reported on stderr and never stops the shell.
infisical-token() {
  local conf_dir="${INFISICAL_CONF_DIR:-${HOME}/.config/infisical}"
  local auth_file="${INFISICAL_AUTH_FILE:-${conf_dir}/auth.env}"
  local instance_file="${INFISICAL_INSTANCE_FILE:-${conf_dir}/instance.env}"
  local cache_file="${INFISICAL_TOKEN_FILE:-${HOME}/.cache/infisical/token}"

  local domain project environment client_id client_secret
  local bin token expires now line count

  # The context, so the plain Infisical commands find the project without a
  # flag.
  domain="$(_infisical_setting INFISICAL_DOMAIN "${instance_file}")" || domain=""
  project="$(_infisical_setting INFISICAL_PROJECT_ID "${instance_file}")" || project=""
  environment="$(_infisical_setting INFISICAL_ENVIRONMENT "${instance_file}")" || environment=""

  if [ -n "${domain}" ]; then export INFISICAL_DOMAIN="${domain}"; fi
  if [ -n "${project}" ]; then export INFISICAL_PROJECT_ID="${project}"; fi
  if [ -n "${environment}" ]; then export INFISICAL_ENVIRONMENT="${environment}"; fi

  # A cached token that is still good.
  token=""
  expires=""
  count=0
  if [ -r "${cache_file}" ]; then
    while IFS= read -r line || [ -n "${line}" ]; do
      case "${count}" in
        0) token="${line}"; count=1 ;;
        1) expires="${line}"; count=2 ;;
        *) break ;;
      esac
    done <"${cache_file}"
  fi

  now="$(date +%s 2>/dev/null || printf '0')"
  if [ -n "${token}" ] && [ -n "${expires}" ] && [ "${expires}" -gt "${now}" ]; then
    export INFISICAL_TOKEN="${token}"
    return 0
  fi

  # Mint a new one. The client secret goes through the environment, so it
  # never reaches a command line.
  client_id="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_ID "${auth_file}")" || client_id=""
  client_secret="$(_infisical_setting INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET "${auth_file}")" || client_secret=""
  if [ -z "${client_id}" ] || [ -z "${client_secret}" ]; then
    # Not set up yet. This runs at every shell start, so it stays quiet and
    # leaves the guidance to the playbook and to infisical-setup.
    return 1
  fi

  bin="$(_infisical_resolve_binary)" || {
    printf 'infisical: the infisical binary was not found\n' >&2
    return 1
  }

  token="$(
    INFISICAL_UNIVERSAL_AUTH_CLIENT_ID="${client_id}" \
      INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET="${client_secret}" \
      INFISICAL_DOMAIN="${domain}" \
      "${bin}" login --method=universal-auth --silent --plain
  )" || {
    printf 'infisical: the login failed; check the credentials in %s\n' "${auth_file}" >&2
    return 1
  }

  if [ -z "${token}" ]; then
    printf 'infisical: the login returned no token\n' >&2
    return 1
  fi

  expires="$(_infisical_jwt_exp "${token}" | sed -n 's/.*"exp" *: *\([0-9][0-9]*\).*/\1/p' | head -1)"
  if [ -z "${expires}" ]; then
    printf 'infisical: the token has no expiry in it; not caching it\n' >&2
    export INFISICAL_TOKEN="${token}"
    return 0
  fi

  mkdir -p "$(dirname "${cache_file}")" 2>/dev/null || true
  chmod 0700 "$(dirname "${cache_file}")" 2>/dev/null || true
  (umask 077 && printf '%s\n%s\n' "${token}" "${expires}" >"${cache_file}") 2>/dev/null || true

  export INFISICAL_TOKEN="${token}"
  return 0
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
