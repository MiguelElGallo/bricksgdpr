#!/usr/bin/env bash
set -euo pipefail

mode="${1:---tree}"
if [[ "$mode" != "--tree" && "$mode" != "--history" ]]; then
  echo "Usage: $0 [--tree|--history]" >&2
  exit 2
fi

for command_name in git rg; do
  if ! command -v "$command_name" >/dev/null; then
    echo "Required command is not available: ${command_name}." >&2
    exit 2
  fi
done

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

file_list="$(mktemp)"
trap 'rm -f "$file_list"' EXIT
git ls-files --cached --others --exclude-standard -z >"$file_list"

failed=0

publication_commits() {
  {
    git rev-parse HEAD
    git rev-list --branches --tags --remotes
  } | sort -u
}

report_tree_rule() {
  local rule="$1" pattern="$2" matches
  matches="$({
    xargs -0 rg -n -H --no-heading --color never -e "$pattern" <"$file_list" || true
  } | sed -E 's#^([^:]+:[0-9]+):.*#\1#' | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "${rule}:"
    echo "$matches"
    failed=1
  fi
}

report_history_rule() {
  local rule="$1" pattern="$2" matches
  matches="$({
    while IFS= read -r commit; do
      git grep -n -I -E "$pattern" "$commit" -- . || true
    done < <(publication_commits)
  } | sed -E 's#^([0-9a-f]+:[^:]+:[0-9]+):.*#\1#' | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "${rule}:"
    echo "$matches"
    failed=1
  fi
}

report_history_metadata_rule() {
  local rule="$1" pattern="$2" matches
  matches="$({
    while IFS= read -r commit; do
      if git show -s --format='%an%n%ae%n%cn%n%ce%n%B' "$commit" \
        | rg -q --color never -e "$pattern"; then
        echo "$commit"
      fi
    done < <(publication_commits)
  } | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "${rule} in commit metadata or message:"
    echo "$matches"
    failed=1
  fi
}

report_tag_metadata_rule() {
  local rule="$1" pattern="$2" matches
  matches="$({
    while IFS= read -r tag_ref; do
      if git for-each-ref --format='%(contents)' "$tag_ref" \
        | rg -q --color never -e "$pattern"; then
        echo "$tag_ref"
      fi
    done < <(git for-each-ref --format='%(refname)' refs/tags/)
  } | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "${rule} in tag metadata:"
    echo "$matches"
    failed=1
  fi
}

report_tree_emails() {
  local matches
  matches="$({
    xargs -0 rg -n -H -o --no-heading --color never \
      -g '!uv.lock' \
      -e '[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}' \
      <"$file_list" || true
  } | awk -F: '
      {
        email = $NF
        domain = tolower(email)
        sub(/^.*@/, "", domain)
        if (domain !~ /(^|\.)invalid$/ &&
            domain !~ /(^|\.)example$/ &&
            domain != "example.com" &&
            domain != "example.net" &&
            domain != "example.org" &&
            domain != "users.noreply.github.com" &&
            domain != "noreply.github.com" &&
            tolower(email) != "noreply@github.com") {
          print $1 ":" $2
        }
      }
    ' | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "non-reserved email address:"
    echo "$matches"
    failed=1
  fi
}

report_history_emails() {
  local matches
  matches="$({
    while IFS= read -r commit; do
      git grep -n -I -E -o \
        '[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}' \
        "$commit" -- . ':(exclude)uv.lock' || true
    done < <(publication_commits)
  } | awk -F: '
      {
        email = $NF
        domain = tolower(email)
        sub(/^.*@/, "", domain)
        if (domain !~ /(^|\.)invalid$/ &&
            domain !~ /(^|\.)example$/ &&
            domain != "example.com" &&
            domain != "example.net" &&
            domain != "example.org" &&
            domain != "users.noreply.github.com" &&
            domain != "noreply.github.com" &&
            tolower(email) != "noreply@github.com") {
          print $1 ":" $2 ":" $3
        }
      }
    ' | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "non-reserved email address:"
    echo "$matches"
    failed=1
  fi
}

report_history_metadata_emails() {
  local matches
  matches="$({
    while IFS= read -r commit; do
      git show -s --format='%ae%n%ce%n%B' "$commit" \
        | rg -o --no-heading --color never \
          -e '[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}' \
        | awk -v commit="$commit" '{ print commit ":" $0 }' || true
    done < <(publication_commits)
  } | awk -F: '
      {
        email = $NF
        domain = tolower(email)
        sub(/^.*@/, "", domain)
        if (domain !~ /(^|\.)invalid$/ &&
            domain !~ /(^|\.)example$/ &&
            domain != "example.com" &&
            domain != "example.net" &&
            domain != "example.org" &&
            domain != "users.noreply.github.com" &&
            domain != "noreply.github.com" &&
            tolower(email) != "noreply@github.com") {
          print $1
        }
      }
    ' | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "non-reserved email address in commit metadata:"
    echo "$matches"
    failed=1
  fi
}

report_tag_metadata_emails() {
  local matches
  matches="$({
    while IFS= read -r tag_ref; do
      git for-each-ref --format='%(taggeremail) %(contents)' "$tag_ref" \
        | rg -o --no-heading --color never \
          -e '[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}' \
        | awk -v tag_ref="$tag_ref" '{ print tag_ref ":" $0 }' || true
    done < <(git for-each-ref --format='%(refname)' refs/tags/)
  } | awk -F: '
      {
        email = $NF
        domain = tolower(email)
        sub(/^.*@/, "", domain)
        if (domain !~ /(^|\.)invalid$/ &&
            domain !~ /(^|\.)example$/ &&
            domain != "example.com" &&
            domain != "example.net" &&
            domain != "example.org" &&
            domain != "users.noreply.github.com" &&
            domain != "noreply.github.com" &&
            tolower(email) != "noreply@github.com") {
          print $1
        }
      }
    ' | sort -u)"
  if [[ -n "$matches" ]]; then
    echo "non-reserved email address in tag metadata:"
    echo "$matches"
    failed=1
  fi
}

workspace_host='(dbc-[[:alnum:]-]+\.(cloud\.)?databricks\.com|adb-[0-9]+\.[0-9]+\.azuredatabricks\.net)'
warehouse_id='(/sql/1\.0/warehouses/[0-9a-f]{16}|DATABRICKS_WAREHOUSE_ID[[:space:]]*=[[:space:]]*[0-9a-f]{16}|warehouse_id:[[:space:]]*[0-9a-f]{16})'
account_id='DATABRICKS_ACCOUNT_ID[[:space:]]*=[[:space:]]*[0-9a-f]{8}-[0-9a-f-]{27,}'
group_id='(PRIVACY_ADMIN|RESTRICTED_USER|CASE_USER)_GROUP_ID[[:space:]]*=[[:space:]]*[0-9]{5,}'
home_path='/Users/[[:alnum:]_.-]+/'
known_token='(dapi[a-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,})'
private_key='BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY'
plausible_phone='\+[1-9][0-9 -]{7,}[0-9]'

if [[ "$mode" == "--history" ]]; then
  report_history_rule "Databricks workspace host" "$workspace_host"
  report_history_rule "Databricks warehouse identifier" "$warehouse_id"
  report_history_rule "Databricks account identifier" "$account_id"
  report_history_rule "Databricks group identifier" "$group_id"
  report_history_rule "personal home path" "$home_path"
  report_history_rule "credential-shaped token" "$known_token"
  report_history_rule "private key material" "$private_key"
  report_history_rule "plausible international telephone number" "$plausible_phone"
  report_history_emails
  for metadata_rule in \
    "Databricks workspace host|$workspace_host" \
    "Databricks warehouse identifier|$warehouse_id" \
    "Databricks account identifier|$account_id" \
    "Databricks group identifier|$group_id" \
    "personal home path|$home_path" \
    "credential-shaped token|$known_token" \
    "private key material|$private_key" \
    "plausible international telephone number|$plausible_phone"; do
    report_history_metadata_rule "${metadata_rule%%|*}" "${metadata_rule#*|}"
    report_tag_metadata_rule "${metadata_rule%%|*}" "${metadata_rule#*|}"
  done
  report_history_metadata_emails
  report_tag_metadata_emails
else
  report_tree_rule "Databricks workspace host" "$workspace_host"
  report_tree_rule "Databricks warehouse identifier" "$warehouse_id"
  report_tree_rule "Databricks account identifier" "$account_id"
  report_tree_rule "Databricks group identifier" "$group_id"
  report_tree_rule "personal home path" "$home_path"
  report_tree_rule "credential-shaped token" "$known_token"
  report_tree_rule "private key material" "$private_key"
  report_tree_rule "plausible international telephone number" "$plausible_phone"
  report_tree_emails
fi

if (( failed != 0 )); then
  echo "Publication safety check failed. Matched values are intentionally redacted." >&2
  exit 1
fi

echo "Publication safety check passed (${mode#--})."
