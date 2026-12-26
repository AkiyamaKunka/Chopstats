#!/usr/bin/env bash
set -euo pipefail

# Match bytes, not characters. In the Mac's default locale, git 2.49 from
# Homebrew found no key on a line that also holds bytes that are not
# UTF-8, which is most of any binary file, the very blobs the history
# scan reads on purpose (2026-12-12).
export LC_ALL=C

fail() {
  echo "security check failed: $*" >&2
  exit 1
}

# In the work tree, from its top. Outside a repository, inside .git and
# in a bare clone, every git command below fails quietly and the check
# used to "pass" (there rev-parse succeeds and prints "false"); from a
# subdirectory, every pathspec read only that subdirectory.
[ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] ||
  fail "run it inside the repository's work tree"
cd "$(git rev-parse --show-toplevel)"

# Runtime, personal and signing files. A name.example template is the
# safe copy and may be committed. "*" matches "/" too: any folder. The
# files that hold keys are in .gitignore under the same names.
forbidden_paths=(
  '*.env*'                                # .env, server.env, their backups
  '*calorie_tracker_upload.json*'         # the upload watcher's config
  '*oauth[12]_token.json*' '*garmin_tokens*' '*garminconnect*'
  'logs/*' 'reports/*'
  '*.db' '*.sqlite3' '*.pyc' '*__pycache__*'
  'dietary_profile.txt'
  '*.shortcut' '*.wflow'
  '*.p8' '*.p12' '*.jks' '*.keystore' '*.mobileprovision' '*.cer'
  '*.certSigningRequest' '*key.properties'
)

# Between a key's name and its value: \ " ' space = and :, so that escaped
# JSON (\"PUSHPLUS_TOKEN\": \"...) matches too. Single quotes keep the
# backslash ("\"" is a bare quote), and [\\ holds it in any regex dialect.
is='[\\"'"'"' =:]+'
random_value='[A-Za-z0-9+/_-]{24,}'

# Credential formats. ONE list for the HEAD scan and the history scan, so
# that a format added to one is never missing from the other (review
# 2026-11-12: the history copy lacked private keys and the xAI, OpenRouter
# and GitHub tokens).
credential_formats=(
  'AIza[0-9A-Za-z_-]{20,}'                          # Google (Gemini)
  'AQ\.[A-Za-z0-9_-]{30,}'                          # Google, the newer format
  '[0-9]{8,}:[A-Za-z0-9_-]{20,}'                    # Telegram bot
  "PUSHPLUS_TOKEN${is}[0-9a-f]{32}"
  'sk-ant-(api|oat|admin)[0-9A-Za-z_-]{20,}'        # Anthropic
  'sk-(proj|svcacct|admin|ws)-[0-9A-Za-z_-]{20,}'   # OpenAI and others
  'sk-[A-Za-z0-9]{32,}'                             # OpenAI, DeepSeek, Qwen
  'sk-or-v1-[0-9a-f]{40,}'                          # OpenRouter
  'xai-[A-Za-z0-9]{40,}'                            # xAI (Grok)
  '[0-9a-f]{32}\.[A-Za-z0-9]{16}'                   # Zhipu (GLM)
  'gh[pousr]_[A-Za-z0-9]{30,}'                      # GitHub
  'github_pat_[A-Za-z0-9_]{40,}'                    # GitHub, fine-grained
  '[?&;]key=[A-Za-z0-9%+/_-]{24,}'                  # the upload key in a setup link
  '-----BEGIN ([A-Z]+ )?PRIVATE KEY( BLOCK)?-----'  # e.g. an App Store Connect .p8
)

# Keys with no shape of their own, known by the name before a random
# value. For both scans too.
named_keys=(
  '_API_KEY' '_KEY_RETIRING' 'UPLOAD_KEY'      # the upload key: .env, server.env
  '[Aa][Pp][Ii]-[Kk][Ee][Yy]' 'api_key'        # in a request, in JSON
  '_PLAN_KEY'                                  # GLM and Doubao plans
  'oauth_token' '_token_secret' 'access_token' 'refresh_token'  # Garmin
)

# The owner's own values: the old server keys, the chat id, the VM's
# address. HEAD only: copies from before 2026-07-05 are in the history
# main was published with, and only a rewrite could take them back. So
# are old server keys under the plain name API_KEY.
personal_formats=(
  'termux-super-secret' 'secret-android-key' '136\.112\.' '8675[0-9]+'
  'TELEGRAM_BOT_TOKEN</key>'
  "API_KEY$is$random_value"
)

# Values marked fake. Matched against the value alone, never the rest of
# its line or its path: a real key on a line that says "placeholder", or
# in a file called EXAMPLE, still fails.
allowed_values='FAKE_TOKEN|oat01-NEW|EXAMPLE|placeholder|SENTINEL'
allowed_values+='|replace-with-|same-random-value'  # in the docs and templates

alternatives() {
  local IFS='|'
  printf '(%s)' "$*"
}
# Two patterns, not one: git's regex slows down with the length of an
# alternation, and the history scan reads every commit.
credentials=(
  -e "$(alternatives "${credential_formats[@]}")"
  -e "$(alternatives "${named_keys[@]}")$is$random_value"
)

# Reads `git grep -z -n -o` records and prints "<where>:<line>: <start>..."
# for each value that is not marked fake. Never the whole value: CI logs
# are public.
report_values() {
  local where line value
  while IFS= read -r -d '' where && IFS= read -r -d '' line &&
    IFS= read -r value; do
    if [[ ! $value =~ $allowed_values ]]; then
      printf '%s:%s: %s...\n' "$where" "$line" "${value:0:6}"
    fi
  done
}

tracked_forbidden=$(
  git ls-files "${forbidden_paths[@]}" 2>/dev/null |
    grep -v -E '(^|/)[^/]*\.example$' || true
)

if [ -n "$tracked_forbidden" ]; then
  echo "$tracked_forbidden" >&2
  fail "runtime, personal, or generated files are tracked"
fi

# -a: binaries are read too, as in the history scan below.
secret_matches=$(
  git grep -z -n -a -o -E "${credentials[@]}" \
    -e "$(alternatives "${personal_formats[@]}")" \
    -- . ':!*.jpg' ':!*.jpeg' ':!*.png' ':!*.heic' ':!*.heif' \
    ':!scripts/check_public_safety.sh' \
    2>/dev/null | report_values || true
)

if [ -n "$secret_matches" ]; then
  echo "$secret_matches" >&2
  fail "secret-like values found in tracked files"
fi

# A whole Google key, marked fake or not: GitHub's secret scanning goes by
# the shape alone and mails the owner an alarm (2026-12-26, for two made-up
# keys in tests). HEAD only: those two are in the history.
whole_google_keys=$(
  git grep -n -a -o -E 'AIza[0-9A-Za-z_-]{35}' \
    -- . ':!*.jpg' ':!*.jpeg' ':!*.png' ':!*.heic' ':!*.heif' \
    2>/dev/null | cut -d: -f1,2 || true
)

if [ -n "$whole_google_keys" ]; then
  echo "$whole_google_keys" >&2
  fail "a made-up Google key in one piece: write it in two ('AIza' 'Sy...')"
fi

# HISTORY, not just HEAD. A credential committed once and "scrubbed"
# later is still public forever the moment the repo is — which is exactly
# what happened here: a real Gemini key lived in config.py from the
# initial commit until 3b89473 removed it (found 2026-08-01). This check
# is opt-in (PUBLIC_SAFETY_SCAN_HISTORY=1) because a full-history grep is
# slow; run it before ANY push to a public remote.
if [ "${PUBLIC_SAFETY_SCAN_HISTORY:-}" = "1" ]; then
  # Which history to walk. Default --all (every ref: "is this repo safe
  # to publish?"). The publish script narrows it to the orphan branch it
  # just built, because that branch's history is what actually ships —
  # main's dirty ancestry is deliberately NOT part of it.
  history_refs="${PUBLIC_SAFETY_HISTORY_REFS:---all}"
  # A typo, or an --exclude with no --all after it, names no commits:
  # rev-list's error was swallowed and the empty scan said "clean".
  commits=$(git rev-list $history_refs 2>/dev/null) || commits=
  [ -n "$commits" ] ||
    fail "PUBLIC_SAFETY_HISTORY_REFS='$history_refs' names no commits to scan"

  # Forbidden files already in the history main was published with,
  # exempt by exact content (blob id): any other copy still fails.
  published_blobs=' 9ffc230fe893fa22fda9c39e71156fd6a6a61991 '
  empty_tree=$(git hash-object -t tree /dev/null)

  history_matches=$(
    printf '%s\n' "$commits" | while read -r commit; do
      # NO -I: the initial commit's __pycache__/*.pyc blobs provably
      # contain the Gemini, Telegram and PushPlus secrets as string
      # constants, and -I (skip binaries) walked straight past them. Any
      # future .pyc, .db or bundled APK would hide a key the same way.
      # -a makes -o print the value from a binary blob too.
      git grep -z -n -a -o -E "${credentials[@]}" \
        "$commit" -- . ':!tests/*' ':!scripts/check_public_safety.sh' \
        2>/dev/null | report_values || true
      # A forbidden file a later commit deleted is still published: list
      # every one in this commit's tree, as the tree's own diff.
      git diff-tree -r --raw "$empty_tree" "$commit" \
        -- "${forbidden_paths[@]}" 2>/dev/null |
        while IFS=$'\t' read -r meta path; do
          read -r _ _ _ blob _ <<<"$meta"
          # "(pattern)": bash 3.2 (macOS) misreads a bare "pattern)"
          # inside $( ) as the end of the substitution.
          case "$path" in (*.example) continue ;; esac
          case "$published_blobs" in (*" $blob "*) continue ;; esac
          printf '%s:%s\n' "$commit" "$path"
        done || true
    done || true
  )
  if [ -n "$history_matches" ]; then
    echo "$history_matches" >&2
    fail "secret-like values or forbidden files found in git HISTORY (rewrite required before publishing)"
  fi
  echo "history scan clean"
fi

echo "public safety check passed"
