#!/usr/bin/env bash
set -euo pipefail
LC_ALL=C

usage() {
  cat <<'EOF'
Usage: form-audit.sh [--root DIR] [--strict] [--exclude REGEX] [--quiet]

Read-only baseline audit for form naming and repository layout rules.
Tracked paths are checked; semantic function/variable names still require review.
Reference Git submodules under refer/git-rep are checked for .gitmodules metadata,
README sources, and analysis-document placement.

Options:
  --root DIR       Git repository root (default: current repository)
  --strict         Exit 1 when warnings or errors are found
  --exclude REGEX  Skip paths matching an extended regular expression
  --quiet          Suppress the stderr summary
  -h, --help       Show this help

Output:
  TSV: severity<TAB>rule<TAB>path<TAB>message

Environment:
  FORM_ALLOWED_TOP_DIRS  Colon-separated extra top-level directory names
EOF
}

die() {
  printf 'form-audit: %s\n' "$*" >&2
  exit 2
}

ROOT=
STRICT=0
QUIET=0
declare -a USER_EXCLUDES=()

while (($# > 0)); do
  case "$1" in
    --root)
      (($# >= 2)) || die "--root requires DIR"
      ROOT=$2
      shift 2
      ;;
    --strict)
      STRICT=1
      shift
      ;;
    --exclude)
      (($# >= 2)) || die "--exclude requires REGEX"
      USER_EXCLUDES+=("$2")
      shift 2
      ;;
    --quiet)
      QUIET=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

if [[ -z "$ROOT" ]]; then
  ROOT=$(git rev-parse --show-toplevel 2>/dev/null) ||
    die "current directory is not inside a Git repository"
fi
[[ -d "$ROOT" ]] || die "root directory does not exist: $ROOT"
ROOT=$(cd "$ROOT" && pwd -P)
git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
  die "not a Git worktree: $ROOT"

REPO_NAME=${ROOT##*/}
if [[ "$REPO_NAME" =~ [A-Z] ]]; then
  REPO_CLASS=complex
else
  REPO_CLASS=simple
fi
LOWER_REPO_NAME=$(printf '%s' "$REPO_NAME" | tr '[:upper:]' '[:lower:]')
RTD_DOC_DIRS=$'\n'
RTD_ROOT_CONFIG=0
HAS_ROOT_README=0
DOCS_INDEX_EXISTS=0
DOC_INDEX_REPORTED=0
SKILL_DIRS=$'\n'
SKILL_HAS_MAIN=$'\n'
SKILL_HAS_AGENTS=$'\n'
SKILL_INDEX_EXISTS=0

declare -a ALLOWED_TOP=(data docs logs refer skills)
if [[ "$REPO_CLASS" == complex ]]; then
  ALLOWED_TOP+=("$LOWER_REPO_NAME" cpp)
else
  ALLOWED_TOP+=(bin lib hooks plugins tools static)
fi
if [[ -n "${FORM_ALLOWED_TOP_DIRS:-}" ]]; then
  IFS=':' read -r -a EXTRA_TOP <<<"$FORM_ALLOWED_TOP_DIRS"
  ALLOWED_TOP+=("${EXTRA_TOP[@]}")
fi

FINDINGS=0
ERRORS=0
WARNINGS=0

sanitize() {
  local value=$1
  value=${value//$'\t'/ }
  value=${value//$'\n'/ }
  printf '%s' "$value"
}

report() {
  local severity=$1 rule=$2 path=$3 message=$4
  if is_user_excluded "$path"; then
    return 0
  fi
  FINDINGS=$((FINDINGS + 1))
  case "$severity" in
    ERROR) ERRORS=$((ERRORS + 1)) ;;
    WARNING) WARNINGS=$((WARNINGS + 1)) ;;
  esac
  printf '%s\t%s\t%s\t%s\n' \
    "$severity" "$rule" "$(sanitize "$path")" "$(sanitize "$message")"
}

is_allowed_top() {
  local top=$1 allowed
  for allowed in "${ALLOWED_TOP[@]}"; do
    [[ "$top" == "$allowed" ]] && return 0
  done
  return 1
}

is_excluded() {
  local path=$1 pattern
  case "$path" in
    .git/*|.opencode/*|data/*|refer/*|skills/form/references/source-snapshots/*|\
    node_modules/*|*/node_modules/*|vendor/*|*/vendor/*|\
    third_party/*|*/third_party/*|.venv/*|*/.venv/*|\
    site-packages/*|*/site-packages/*|build/*|*/build/*|\
    dist/*|*/dist/*|CMakeFiles/*|*CMakeFiles/*|*.min.*)
      return 0
      ;;
  esac
  if ((${#USER_EXCLUDES[@]} > 0)); then
    for pattern in "${USER_EXCLUDES[@]}"; do
      if [[ "$path" =~ $pattern ]]; then
        return 0
      fi
    done
  fi
  return 1
}

is_user_excluded() {
  local path=$1 pattern
  if ((${#USER_EXCLUDES[@]} > 0)); then
    for pattern in "${USER_EXCLUDES[@]}"; do
      if [[ "$path" =~ $pattern ]]; then
        return 0
      fi
    done
  fi
  return 1
}

is_code_extension() {
  case "$1" in
    h|hh|hpp|hxx|c|cc|cpp|cxx|cu|cuh|py|pyx|pxd|sh|bash|zsh|js|ts|css|json)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_named_exception() {
  case "$1" in
    AGENTS.md|README.md|LICENSE|Makefile|Dockerfile|CMakeLists.txt|CMakeLists-*.txt)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_agent_log_name() {
  local base=$1
  [[ "$base" =~ ^v[0-9]{8}(-[0-9]+)?\.txt$ ]] ||
    [[ "$base" =~ ^v[0-9]{10}(-[0-9]+)?\.txt$ ]] ||
    [[ "$base" =~ ^v[0-9]{12}(-[0-9]+)?\.txt$ ]] ||
    [[ "$base" =~ ^v[0-9]{14}(-[0-9]+)?\.txt$ ]] ||
    [[ "$base" =~ ^v[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{2}(-[0-9]+)?\.txt$ ]] ||
    [[ "$base" =~ ^v[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{2}(-[0-9]+)?\.txt$ ]] ||
    [[ "$base" =~ ^v[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9]{2}(-[0-9]+)?\.txt$ ]]
}

path_has_tag_name() {
  local path=$1
  [[ "$path" =~ (^|[/._-])(stab|dev|bug|test)[0-9]+(_[0-9]+)*([/._-]|$) ]]
}

is_rtd_source_path() {
  local path=$1 dir
  while IFS= read -r dir; do
    [[ -n "$dir" ]] || continue
    [[ "$path" == "$dir/"* ]] && return 0
  done <<<"$RTD_DOC_DIRS"
  return 1
}

while IFS= read -r -d '' path; do
  case "$path" in
    .readthedocs.yaml)
      RTD_ROOT_CONFIG=1
      ;;
    README.md)
      HAS_ROOT_README=1
      ;;
    docs/AGENTS.md)
      DOCS_INDEX_EXISTS=1
      ;;
    skills/AGENTS.md)
      SKILL_INDEX_EXISTS=1
      ;;
    docs/*/.readthedocs.yaml)
      rel=${path#docs/}
      lang=${rel%%/*}
      if [[ -n "$lang" && "$rel" == "$lang/.readthedocs.yaml" ]]; then
        case "$RTD_DOC_DIRS" in
          *$'\n'"docs/$lang"$'\n'*) ;;
          *) RTD_DOC_DIRS="${RTD_DOC_DIRS}docs/$lang"$'\n' ;;
        esac
      fi
      ;;
    skills/*/*)
      rest=${path#skills/}
      skill_name=${rest%%/*}
      skill_sub=${rest#*/}
      if [[ -n "$skill_name" ]]; then
        case "$SKILL_DIRS" in
          *$'\n'"$skill_name"$'\n'*) ;;
          *) SKILL_DIRS="${SKILL_DIRS}${skill_name}"$'\n' ;;
        esac
        case "$skill_sub" in
          SKILL.md)
            case "$SKILL_HAS_MAIN" in
              *$'\n'"$skill_name"$'\n'*) ;;
              *) SKILL_HAS_MAIN="${SKILL_HAS_MAIN}${skill_name}"$'\n' ;;
            esac
            ;;
          AGENTS.md)
            case "$SKILL_HAS_AGENTS" in
              *$'\n'"$skill_name"$'\n'*) ;;
              *) SKILL_HAS_AGENTS="${SKILL_HAS_AGENTS}${skill_name}"$'\n' ;;
            esac
            ;;
        esac
      fi
      ;;
  esac
done < <(git -C "$ROOT" ls-files -z)

SEEN_TOP=$'\n'
while IFS= read -r -d '' path; do
  [[ "$path" == */* ]] || continue
  top=${path%%/*}
  case "$SEEN_TOP" in
    *$'\n'"$top"$'\n'*) continue ;;
  esac
  SEEN_TOP="${SEEN_TOP}${top}"$'\n'
  if ! is_excluded "$top/" && ! is_allowed_top "$top"; then
    report WARNING UNLISTED_TOP_DIR "$top/" \
      "top-level directory is outside the form whitelist"
  fi
done < <(git -C "$ROOT" ls-files -z)

while IFS= read -r -d '' path; do
  if is_excluded "$path"; then
    continue
  fi

  base=${path##*/}
  ext=
  [[ "$base" == *.* ]] && ext=${base##*.}

  if path_has_tag_name "$path"; then
    report WARNING TAG_NAME_IN_PATH "$path" \
      "Git tag names may be referenced in update notes, comments, and logs, but must not name paths"
  fi

  if [[ "$base" =~ [[:space:]] ]]; then
    report WARNING FILE_WHITESPACE "$path" "filename contains whitespace"
  fi

  case "$base" in
    AGENT.md)
      report ERROR AGENT_FILE_SINGULAR "$path" \
        "agent instruction files must use AGENTS.md; merge or rename AGENT.md"
      ;;
  esac

  case "$base" in
    *.bak|*.tmp|*.orig|*.rej|*.swp|*.swo|*.sw?)
      report ERROR STALE_BACKUP "$path" "tracked temporary or backup file"
      ;;
  esac

  if is_code_extension "$ext" && [[ "$base" =~ [A-Z] ]] &&
     ! is_named_exception "$base"; then
    report WARNING FILE_UPPERCASE "$path" \
      "code filename should be all lowercase"
  fi

  case "$path" in
    docs/.gitignore) ;;
    docs/*)
      if is_rtd_source_path "$path"; then
        :
      else
        case "$ext" in
          tex|pdf|md|png|jpg|jpeg|gif|svg|webp) ;;
          *)
            report WARNING DOC_EXTENSION "$path" \
              "docs/ only allows task documents and image attachments"
            ;;
        esac
      fi
      ;;
  esac

  case "$path" in
    logs/AGENTS.md|logs/.gitignore) ;;
    logs/*)
      case "$ext" in
        log|json|tsv|csv|txt) ;;
        *)
          report WARNING LOG_EXTENSION "$path" \
            "logs/ only allows AGENTS.md and log/json/tsv/csv/txt files"
          ;;
      esac
      case "$base" in
        v[0-9]*.txt)
          is_agent_log_name "$base" ||
            report WARNING LOG_TIMESTAMP_NAME "$path" \
              "agent log must use vYYYYMMDD[HH[MM[SS]]].txt, optional -N suffix, or hyphenated equivalent"
          ;;
      esac
      ;;
  esac

  case "$base" in
    *.log)
      case "$path" in
        logs/*) ;;
        *)
          report WARNING LOG_OUTSIDE_LOGS "$path" \
            "log file is outside logs/"
          ;;
      esac
      ;;
  esac

  case "$ext" in
    npy|npz|pt|pth|h5|hdf5|lime)
      case "$path" in
        data/*) ;;
        *)
          report WARNING DATA_OUTSIDE_DATA "$path" \
            "data-like file is outside data/"
          ;;
      esac
      ;;
  esac

  if [[ "$REPO_CLASS" == complex ]]; then
    case "$path" in
      */testing/*) ;;
      */tests/*)
        report WARNING TEST_LOCATION "$path" \
          "complex repository tests should live under <lowercase-repo>/testing/"
        ;;
      *)
        case "$base" in
          test_*.py|*_test.py|*.test.sh)
            report WARNING TEST_LOCATION "$path" \
              "complex repository test is outside <lowercase-repo>/testing/"
            ;;
        esac
        ;;
    esac
  fi
done < <(git -C "$ROOT" ls-files -z)

if ((HAS_ROOT_README == 0)); then
  report WARNING README_MISSING README.md \
    "repository root requires README.md documenting the user contract"
elif [[ -f "$ROOT/README.md" && ! -s "$ROOT/README.md" ]]; then
  report WARNING README_EMPTY README.md \
    "README.md is empty; add the user contract"
fi

while IFS= read -r -d '' path; do
  case "$path" in
    docs/.gitignore|docs/AGENTS.md) continue ;;
  esac
  if is_rtd_source_path "$path"; then
    continue
  fi
  if ((DOCS_INDEX_EXISTS == 0)); then
    if ((DOC_INDEX_REPORTED == 0)); then
      report WARNING DOC_INDEX_MISSING docs/AGENTS.md \
        "docs/ files are tracked but docs/AGENTS.md index is missing"
      DOC_INDEX_REPORTED=1
    fi
    continue
  fi
  doc_base=${path##*/}
  doc_stem=${doc_base%.*}
  if ! grep -Fq -- "$doc_base" "$ROOT/docs/AGENTS.md" 2>/dev/null &&
     ! grep -Fq -- "$doc_stem" "$ROOT/docs/AGENTS.md" 2>/dev/null; then
    report WARNING DOC_INDEX_MISSING "$path" \
      "tracked docs file is not indexed in docs/AGENTS.md"
  fi
done < <(git -C "$ROOT" ls-files -z -- docs)

if [[ "$SKILL_DIRS" != $'\n' ]]; then
  if ((SKILL_INDEX_EXISTS == 0)); then
    report WARNING SKILLS_INDEX_MISSING skills/AGENTS.md \
      "skills/ directory requires skills/AGENTS.md index"
  fi
  while IFS= read -r skill_name; do
    [[ -n "$skill_name" ]] || continue
    skill_missing=0
    case "$SKILL_HAS_MAIN" in
      *$'\n'"$skill_name"$'\n'*) ;;
      *) skill_missing=1 ;;
    esac
    case "$SKILL_HAS_AGENTS" in
      *$'\n'"$skill_name"$'\n'*) ;;
      *) skill_missing=1 ;;
    esac
    if ((skill_missing == 1)); then
      report WARNING SKILL_FILES_MISSING "skills/$skill_name" \
        "each skill directory requires SKILL.md and AGENTS.md"
    fi
    if [[ -f "$ROOT/skills/$skill_name/SKILL.md" ]]; then
      skill_fm_name=$(awk '
        NR == 1 && $0 == "---" { in_front = 1; next }
        in_front == 1 && $0 == "---" { exit }
        in_front == 1 && $0 ~ /^name:/ {
          sub(/^name:[[:space:]]*/, "");
          gsub(/[[:space:]]+$/, "");
          print;
          exit
        }
      ' "$ROOT/skills/$skill_name/SKILL.md")
      if [[ -n "$skill_fm_name" && "$skill_fm_name" != "$skill_name" ]]; then
        report WARNING SKILL_NAME_MISMATCH "skills/$skill_name/SKILL.md" \
          "frontmatter name '$skill_fm_name' does not match directory '$skill_name'"
      fi
    fi
  done <<<"$SKILL_DIRS"
fi

if ((RTD_ROOT_CONFIG == 1)) && [[ "$RTD_DOC_DIRS" != $'\n' ]]; then
  report WARNING RTD_CONFIG_LAYOUT .readthedocs.yaml \
    "root .readthedocs.yaml conflicts with per-language docs/<lang>/.readthedocs.yaml"
fi

while IFS= read -r rtd_dir; do
  [[ -n "$rtd_dir" ]] || continue
  for rtd_probe in conf.py index.rst requirements.txt; do
    if git -C "$ROOT" check-ignore --no-index -q "$rtd_dir/$rtd_probe"; then
      report WARNING RTD_DOCS_IGNORED "$rtd_dir/$rtd_probe" \
        "Read the Docs source path is ignored by gitignore; negate docs/<lang>/ rules"
    fi
    if ! git -C "$ROOT" ls-files --error-unmatch "$rtd_dir/$rtd_probe" \
      >/dev/null 2>&1; then
      report WARNING RTD_SOURCE_MISSING "$rtd_dir/$rtd_probe" \
        "Read the Docs language directory requires conf.py, index.rst, and requirements.txt"
    fi
  done
done <<<"$RTD_DOC_DIRS"

while IFS= read -r -d '' path; do
  case "$path" in
    data/.gitignore|data/AGENTS.md|data/README.md) ;;
    *)
      report ERROR TRACKED_DATA_CONTENT "$path" \
        "data/ may track only .gitignore, AGENTS.md, and README.md"
      ;;
  esac
done < <(git -C "$ROOT" ls-files -z -- data)

if [[ -d "$ROOT/data" ]]; then
  if [[ ! -f "$ROOT/data/.gitignore" ]]; then
    report ERROR DATA_IGNORE_MISSING "data/.gitignore" \
      "data/.gitignore is required when data/ exists"
  else
    for ignore_entry in '*' '!.gitignore' '!AGENTS.md' '!README.md'; do
      if ! grep -Fqx -- "$ignore_entry" "$ROOT/data/.gitignore"; then
        report ERROR DATA_IGNORE_PATTERN "data/.gitignore" \
          "data/.gitignore is missing required rule: $ignore_entry"
      fi
    done
    cache_probe=data/cache/form-audit-probe
    if [[ -L "$ROOT/data/cache" ]]; then
      # Git never tracks through a symlink, so probe the link entry itself;
      # check-ignore rejects paths below symlinks with "beyond a symbolic link".
      cache_probe=data/cache
    fi
    if ! git -C "$ROOT" check-ignore --no-index -q "$cache_probe"; then
      report ERROR DATA_IGNORE_BYPASS "$cache_probe" \
        "data/.gitignore must ignore cache and all runtime content"
    fi
    for contract_path in data/AGENTS.md data/README.md; do
      if git -C "$ROOT" check-ignore --no-index -q "$contract_path"; then
        report ERROR DATA_CONTRACT_IGNORED "$contract_path" \
          "data contract files must remain explicitly unignored"
      fi
    done
  fi
fi

while IFS= read -r -d '' path; do
  case "$path" in
    .opencode/*|data/*|refer/*|lib/_oh-my-zsh/*|lib/_vim/*|\
    skills/form/references/source-snapshots/*|*.test.sh)
      continue
      ;;
    */env.sh|*.env|*.env.sh) ;;
    *) continue ;;
  esac
  [[ -f "$ROOT/$path" ]] || continue
  if grep -Eqi 'https?://[^/[:space:]@]+:[^/[:space:]@]+@' "$ROOT/$path"; then
    report ERROR INLINE_URL_CREDENTIALS "$path" \
      "env configuration embeds URL userinfo; read credentials outside Git"
  fi
done < <(git -C "$ROOT" ls-files -z)

REF_ROOT_REL=refer/git-rep
REF_README_REL=$REF_ROOT_REL/README.md
REF_HAS_ENTRY=0
REF_HAS_DOCS=0
REF_README_EXISTS=0
REF_GITLINKS=$'\n'
REF_MISPLACED_DOCS=$'\n'

while IFS= read -r -d '' entry; do
  meta=${entry%%$'\t'*}
  path=${entry#*$'\t'}
  mode=${meta%% *}
  case "$path" in
    "$REF_README_REL")
      REF_README_EXISTS=1
      ;;
    "$REF_ROOT_REL/docs"|"$REF_ROOT_REL/docs/"*)
      REF_HAS_DOCS=1
      ;;
    "$REF_ROOT_REL/"*)
      rel=${path#"$REF_ROOT_REL/"}
      child=${rel%%/*}
      [[ -n "$child" ]] || continue
      REF_HAS_ENTRY=1
      if [[ "$path" == "$REF_ROOT_REL/$child" && "$mode" == 160000 ]]; then
        case "$REF_GITLINKS" in
          *$'\n'"$child"$'\n'*) ;;
          *) REF_GITLINKS="${REF_GITLINKS}${child}"$'\n' ;;
        esac
      elif [[ "$path" == "$REF_ROOT_REL/$child/"* ]]; then
        case "$path" in
          "$REF_ROOT_REL/$child/docs/"*)
            ext=${path##*.}
            case "$ext" in
              tex|pdf)
                REF_MISPLACED_DOCS="${REF_MISPLACED_DOCS}${path}"$'\n'
                ;;
            esac
            ;;
        esac
      fi
      ;;
  esac
done < <(git -C "$ROOT" ls-files -s -z -- "$REF_ROOT_REL")

if ((REF_README_EXISTS == 0)) && ((REF_HAS_ENTRY == 1 || REF_HAS_DOCS == 1)); then
  report WARNING REFERENCE_README_MISSING "$REF_README_REL" \
    "refer/git-rep requires a tracked README.md with submodule sources and acknowledgments"
fi

if ((REF_README_EXISTS == 1)) && [[ ! -s "$ROOT/$REF_README_REL" ]]; then
  report WARNING REFERENCE_README_EMPTY "$REF_README_REL" \
    "README.md is empty; record submodule sources and acknowledgments"
fi

while IFS= read -r path; do
  [[ -n "$path" ]] || continue
  report WARNING REFERENCE_DOC_MISPLACED "$path" \
    "TeX/PDF in a non-submodule reference directory: if authored by this repository, move it to refer/git-rep/docs/ and rebuild the reference as a submodule"
done <<<"$REF_MISPLACED_DOCS"

if [[ -f "$ROOT/.gitmodules" ]] &&
   ! git -C "$ROOT" ls-files --error-unmatch .gitmodules >/dev/null 2>&1; then
  report WARNING REFERENCE_SUBMODULE_METADATA ".gitmodules" \
    "submodule metadata must be tracked in Git"
fi

while IFS= read -r child; do
  [[ -n "$child" ]] || continue
  child_path=$REF_ROOT_REL/$child
  url=
  if [[ -f "$ROOT/.gitmodules" ]]; then
    while read -r key value; do
      case "$key" in
        submodule.*.path)
          if [[ "$value" == "$child_path" ]]; then
            sub_name=${key#submodule.}
            sub_name=${sub_name%.path}
            url=$(git -C "$ROOT" config -f .gitmodules --get \
              "submodule.$sub_name.url" 2>/dev/null || true)
            break
          fi
          ;;
      esac
    done < <(git -C "$ROOT" config -f .gitmodules \
      --get-regexp '^submodule\..*\.path$' 2>/dev/null || true)
  fi
  if [[ -z "$url" ]]; then
    report ERROR REFERENCE_SUBMODULE_METADATA "$child_path" \
      "submodule must have matching path and url entries in .gitmodules"
    continue
  fi
  if ((REF_README_EXISTS == 1)); then
    slug=$url
    case "$slug" in
      *://*)
        slug=${slug#*://}
        slug=${slug#*/}
        ;;
      *@*:*)
        slug=${slug#*:}
        ;;
      */*)
        slug=${slug##*/}
        ;;
    esac
    slug=${slug%/}
    slug=${slug%.git}
    if grep -Fq -- "$url" "$ROOT/$REF_README_REL" 2>/dev/null; then
      :
    elif [[ -n "$slug" ]] &&
         grep -Fq -- "$slug" "$ROOT/$REF_README_REL" 2>/dev/null; then
      :
    else
      report WARNING REFERENCE_README_SOURCE_MISSING "$REF_README_REL" \
        "README does not record the source of submodule $child ($url)"
    fi
  fi
done <<<"$REF_GITLINKS"

if ((QUIET == 0)); then
  printf '# form-audit root=%s class=%s findings=%d errors=%d warnings=%d\n' \
    "$ROOT" "$REPO_CLASS" "$FINDINGS" "$ERRORS" "$WARNINGS" >&2
fi

if ((STRICT == 1 && (ERRORS > 0 || WARNINGS > 0))); then
  exit 1
fi
exit 0
