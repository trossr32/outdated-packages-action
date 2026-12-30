#!/usr/bin/env bash
#
# Fail if a .NET solution, an npm project, or both use a package version with a published security
# advisory, whatever its severity and whether the package is asked for directly or another package
# brings it in.
#
# Usage: check-vulnerable-packages.sh <solution or project, or ""> <folder with package-lock.json, or "">
#
# Exits 0 only when every package was checked and nothing was found that has not been accepted. It also
# fails when the advisories could not be read, so a pass always means the packages were checked.
#
# A finding that cannot be fixed yet is accepted in the repository that has it, with a reason:
#   .NET  a NuGetAuditSuppress item with the advisory's link, and the reason in a comment above it
#   npm   a line in .npm-audit-ignore, beside package-lock.json: the advisory's link, then the reason
#
# Optional environment:
#   REPORT_FILE          where to write the markdown report, e.g. to use as a pull request comment
#   REPORT_SCOPE         name shown in the report's headings (default: the solution / npm folder)
#   RUN_URL              link to the workflow run, shown in the report
#   GITHUB_STEP_SUMMARY  the report is added here too (provided automatically by GitHub Actions)
#
# Needs jq, plus dotnet for the .NET check and npm for the npm check.
#
set -uo pipefail

solution="${1:-}"
npm_directory="${2:-}"
help_url="https://github.com/trossr32/outdated-packages-action#fixing-or-accepting-a-vulnerable-package"
work="$(mktemp -d)"
report="$work/report.md"
trap 'rm -rf "$work"' EXIT
failed=0
: > "$report"

if [ -z "$solution" ] && [ -z "$npm_directory" ]; then
  echo "::error::Pass a solution, an npm folder, or both."
  exit 1
fi

# begin <nuget|npm> <default scope>: starts a section. What is found is collected, then written by finish.
begin() {
  : > "$work/problems.txt"
  : > "$work/findings.txt"
  : > "$work/accepted.txt"
  echo "#### Vulnerable $1 packages — \`${REPORT_SCOPE:-$2}\`" >> "$report"
  echo >> "$report"
  if [ -n "${RUN_URL:-}" ]; then printf '_Reported by [this workflow run](%s)._\n\n' "$RUN_URL" >> "$report"; fi
}

# The check could not be completed, or an accepted finding is not written properly.
problem() {
  echo "::error title=Vulnerable package check::$1"
  echo "- $1" >> "$work/problems.txt"
}

# finish <nuget|npm> <heading of the version column>
finish() {
  local package version severity link
  if [ -s "$work/findings.txt" ]; then
    while IFS='|' read -r package version severity link; do
      echo "::error title=Vulnerable package::${package} ${version} has a ${severity} severity advisory: ${link}"
    done < "$work/findings.txt"
    {
      echo '> [!CAUTION]'
      echo "> Vulnerable $1 packages found. [How to fix or accept a finding](${help_url})."
      echo
      echo "| Package | $2 | Severity | Advisory |"
      echo '| --- | --- | --- | --- |'
      sed -E 's/^([^|]*)\|([^|]*)\|([^|]*)\|(.*)$/| \1 | \2 | \3 | \4 |/' "$work/findings.txt"
      echo
    } >> "$report"
    failed=1
  fi
  if [ -s "$work/problems.txt" ]; then
    {
      echo '> [!CAUTION]'
      echo '> The check could not be completed, so there may be vulnerable packages that are not listed here.'
      echo
      cat "$work/problems.txt"
      echo
    } >> "$report"
    failed=1
  fi
  if [ ! -s "$work/findings.txt" ] && [ ! -s "$work/problems.txt" ]; then
    printf '**No vulnerable %s packages found** :rocket:\n\n' "$1" >> "$report"
  fi
  if [ -s "$work/accepted.txt" ]; then
    { echo 'Accepted findings:'; echo; cat "$work/accepted.txt"; echo; } >> "$report"
  fi
}

# Whether NuGet had advisories to compare the packages with. A feed that does not publish any is not an
# error to NuGet: the restore just succeeds without a word. The restore was given an empty cache, so
# what it read is in there. nuget.org always has advisories, and NuGet warns if it can't read them.
has_advisories() {
  [ -n "$(find "$work/http-cache" \( -iname '*vuln*' -o -name '*api.nuget.org*' \) 2> /dev/null)" ]
}

# Without any packages NuGet has no reason to read the advisories. If in doubt there are packages.
has_no_packages() {
  dotnet list "$solution" package --include-transitive --format json 2> /dev/null \
    | jq -e '[.projects[].frameworks[]? | (.topLevelPackages, .transitivePackages)[]?] | length == 0' > /dev/null 2>&1
}

check_dotnet() {
  begin nuget "$solution"

  # Older SDKs ignore the audit settings below and restore without checking anything.
  local sdk exit_code=0
  sdk="$(dotnet --version 2>&1 | tr -d '\r')"
  if ! [[ "$sdk" =~ ^([0-9]+)\.[0-9] ]] || [ "${BASH_REMATCH[1]}" -lt 8 ]; then
    echo "$sdk"
    problem "The .NET check needs the .NET 8 SDK or later, so the packages in ${solution} were not checked."
    finish nuget Version
    return
  fi

  # A PackageReference can hide warnings about itself with NoWarn, which no setting on the command line
  # overrides. MSBuild imports this file after each project's own content.
  echo '<Project><ItemGroup><PackageReference Update="@(PackageReference)" NoWarn="" /></ItemGroup></Project>' \
    > "$work/show-warnings.targets"

  # NuGet looks packages up while it restores. Out of the box it covers indirect packages too, but a
  # project can narrow that, switch it off or hide the warnings, so each setting is given here and wins
  # over the project's. Warnings stay warnings so that one finding does not hide the rest.
  CustomAfterMicrosoftCommonTargets="$work/show-warnings.targets" NUGET_HTTP_CACHE_PATH="$work/http-cache" \
  DOTNET_CLI_UI_LANGUAGE=en dotnet restore "$solution" --force -tl:off --nologo -v:minimal \
    -p:NuGetAudit=true -p:NuGetAuditMode=all -p:NuGetAuditLevel=low \
    -p:TreatWarningsAsErrors=false -p:WarningsAsErrors= -p:NoWarn= \
    > "$work/restore.txt" 2>&1 || exit_code=$?
  tr -d '\r' < "$work/restore.txt" > "$work/restore.log"

  sed -nE "s/.*NU190[1-4]: Package '([^']+)' ([^ ]+) has a known ([a-z]+) severity vulnerability, ([^ ]+).*/\1|\2|\3|\4/p" \
    "$work/restore.log" | sort -u > "$work/findings.txt"

  # Which package asks for it, for the person who has to fix it.
  cut -d'|' -f1 "$work/findings.txt" | sort -u | while read -r package; do
    echo "::group::What brings in ${package}"
    dotnet nuget why "$solution" "$package" < /dev/null || true
    echo "::endgroup::"
  done

  # NU190x lines the pattern above does not match: the advisories could not be read (NU1900, NU1905), or
  # NuGet has changed its wording. Either way the packages were not all checked.
  if grep -E 'NU190[0-9]' "$work/restore.log" | grep -vE "NU190[1-4]: Package '[^']+' [^ ]+ has a known [a-z]+ severity vulnerability, " > "$work/unread.txt"; then
    sort -u "$work/unread.txt"
    problem "NuGet could not check every package in ${solution}. Its message is in the log."
  fi

  if [ "$exit_code" -ne 0 ]; then
    cat "$work/restore.log"
    problem "${solution} did not restore, so its packages were not all checked. The log has the reason."
  elif grep -F 'Unable to find a project to restore' "$work/restore.log"; then
    problem "NuGet found no project to restore in ${solution}, so nothing was checked."
  elif ! has_advisories && ! has_no_packages; then
    problem "None of the NuGet sources for ${solution} publish security advisories, so its packages were not checked. Add https://api.nuget.org/v3/index.json under auditSources in nuget.config."
  fi

  finish nuget Version
}

check_npm() {
  begin npm "$npm_directory"

  local ignore_file="${npm_directory}/.npm-audit-ignore" line link reason
  local pattern='^(https://github\.com/advisories/GHSA(-[0-9a-z]{4}){3})[[:space:]]+([^[:space:]].*)$'
  : > "$work/ignored.txt"
  if [ -f "$ignore_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      if [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]]; then continue; fi
      if [[ "$line" =~ $pattern ]]; then
        printf '%s|%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]}" >> "$work/ignored.txt"
      else
        problem "${ignore_file}: each line needs the advisory's link and then the reason it is accepted. This one does not have both: ${line}"
      fi
    done < "$ignore_file"
  fi

  # npm exits with an error when it finds something, so the report decides, not the exit code.
  (cd "$npm_directory" && npm audit --json --package-lock-only) > "$work/audit.json" 2> "$work/audit.err"
  if ! jq -e '.vulnerabilities | type == "object"' "$work/audit.json" > /dev/null 2>&1; then
    cat "$work/audit.json" "$work/audit.err"
    problem "npm could not check the packages in ${npm_directory}. The log has the reason."
    finish npm 'Vulnerable versions'
    return
  fi

  # "via" holds an advisory, or the name of the package that has one. Only the advisories are listed.
  jq -r '.vulnerabilities[].via[] | objects | [.name, .range, .severity, .url] | map(tostring | gsub("[|]+"; "or")) | join("|")' \
    "$work/audit.json" | tr -d '\r' | sort -u > "$work/npm-all.txt"

  cp "$work/npm-all.txt" "$work/findings.txt"
  while IFS='|' read -r link reason; do
    if grep -qF "|${link}" "$work/npm-all.txt"; then
      echo "Accepted: ${link} (${reason})"
      echo "- ${link} (${reason})" >> "$work/accepted.txt"
      grep -vF "|${link}" "$work/findings.txt" > "$work/npm-left.txt" || true
      mv "$work/npm-left.txt" "$work/findings.txt"
    else
      echo "::warning::${ignore_file} accepts ${link}, which no longer affects this project. Remove the line."
    fi
  done < "$work/ignored.txt"

  if [ -s "$work/findings.txt" ]; then
    echo "::group::What brings them in"
    (cd "$npm_directory" && npm audit --package-lock-only) || true
    echo "::endgroup::"
  fi

  finish npm 'Vulnerable versions'
}

if [ -n "$solution" ]; then check_dotnet; fi
if [ -n "$npm_directory" ]; then check_npm; fi

if [ -n "${REPORT_FILE:-}" ]; then cp "$report" "$REPORT_FILE"; fi
cat "$report" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

if [ "$failed" -ne 0 ]; then
  echo
  echo "How to fix or accept a finding: ${help_url}"
  exit 1
fi
echo "No package here has a published security advisory that is not accepted."
