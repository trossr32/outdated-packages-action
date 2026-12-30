#!/usr/bin/env bash
#
# Try check-vulnerable-packages.sh against small sample projects. Used by tests.yml; runs on its own too:
#
#   bash scripts/test-vulnerable-packages.sh
#
# Needs dotnet (.NET 10 SDK or later), npm and jq. Nothing is built or installed.
#
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/check-vulnerable-packages.sh"
samples="$(mktemp -d)"
trap 'rm -rf "$samples"' EXIT
# shellcheck source=scripts/test-samples.sh
. "$here/test-samples.sh"

# One attempt is enough to show that a source can't be reached.
export NUGET_ENHANCED_MAX_NETWORK_TRY_COUNT=1 npm_config_fetch_retries=0

results="$samples/results"
mkdir "$results"
count=0

# expect <pass|fail> <text the output must have> <what is being shown> <check arguments...>
# The cases don't depend on each other, so a few run at a time. Their results are shown at the end.
expect() {
  while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
  count=$((count + 1))
  run_case "$results/$(printf '%02d' "$count")" "$@" &
}

run_case() {
  local result="$1" want="$2" text="$3" name="$4" got=pass output
  shift 4
  output="$(cd "$samples" && REPORT_FILE="$result.md" GITHUB_STEP_SUMMARY=/dev/null bash "$check" "$@" 2>&1)" || got=fail
  # The report has to agree with the exit code: it must never say that all is well when the check failed.
  local clean=fail
  if grep -qE '^\*\*No vulnerable' "$result.md" && ! grep -qF '[!CAUTION]' "$result.md"; then clean=pass; fi
  if [ "$got" = "$want" ] && [ "$clean" = "$want" ] && grep -qF -- "$text" <<< "$output"; then
    echo "ok: ${name}" > "$result.txt"
  else
    # The check's own "::error" lines are indented so that GitHub does not show them as this script's.
    {
      echo "::error::${name}: expected ${want} with \"${text}\" in the output, and got ${got} (report: ${clean})."
      sed 's/^/    /' <<< "$output"
      sed 's/^/    /' "$result.md"
    } > "$result.txt"
  fi
}

newtonsoft=https://github.com/advisories/GHSA-5crp-9r3c-p9vr
minimist=https://github.com/advisories/GHSA-xvch-5gv4-984h

dotnet_sample direct Newtonsoft.Json 12.0.1
expect fail "Newtonsoft.Json 12.0.1 has a high severity advisory: ${newtonsoft}" \
  ".NET: a package with an advisory fails" direct/Sample.csproj ""

# The sample asks for NSwag alone, which brings in YamlDotNet 16.3.0.
dotnet_sample indirect NSwag.Core.Yaml 14.7.1
expect fail "YamlDotNet 16.3.0 has a high severity advisory" \
  ".NET: a package that another package brings in fails" indirect/Sample.csproj ""

dotnet_sample hidden Newtonsoft.Json 12.0.1 "<NuGetAudit>false</NuGetAudit><NoWarn>NU1903</NoWarn>"
expect fail "Newtonsoft.Json 12.0.1 has a high severity advisory" \
  ".NET: a project cannot switch the check off or hide its warnings" hidden/Sample.csproj ""

dotnet_sample hidden-item Newtonsoft.Json 12.0.1 "" "" 'NoWarn="NU1903" '
expect fail "Newtonsoft.Json 12.0.1 has a high severity advisory" \
  ".NET: a package reference cannot hide its own warnings" hidden-item/Sample.csproj ""

dotnet_sample strict Newtonsoft.Json 12.0.1 "<TreatWarningsAsErrors>true</TreatWarningsAsErrors>"
expect fail "Newtonsoft.Json 12.0.1 has a high severity advisory" \
  ".NET: a project that treats warnings as errors is reported the same way" strict/Sample.csproj ""

dotnet_sample accepted Newtonsoft.Json 12.0.1 "" "<NuGetAuditSuppress Include=\"${newtonsoft}\" />"
expect pass "No package here has a published security advisory" \
  ".NET: an accepted finding passes" accepted/Sample.csproj ""

dotnet_sample clean Newtonsoft.Json 13.0.4
expect pass "No package here has a published security advisory" \
  ".NET: a project without findings passes" clean/Sample.csproj ""

dotnet_sample unrestorable Newtonsoft.Json 999.0.0
expect fail "did not restore" ".NET: a solution that does not restore fails" unrestorable/Sample.csproj ""

mkdir "$samples/empty"
echo '<Solution />' > "$samples/empty/Empty.slnx"
expect fail "found no project to restore" ".NET: a solution without projects fails" empty/Empty.slnx ""

dotnet_sample unreachable Newtonsoft.Json 13.0.4
nuget_config unreachable '<add key="nuget.org" value="https://api.nuget.org/v3/index.json" />' \
  '<add key="unreachable" value="https://localhost:1/v3/index.json" />'
expect fail "NuGet could not check every package" \
  ".NET: advisories that cannot be read fail (NU1900)" unreachable/Sample.csproj ""

# A folder can be a package source, but it has no advisories.
mkdir "$samples/feed"
dotnet_sample no-audit-data Newtonsoft.Json 13.0.4
nuget_config no-audit-data '<add key="nuget.org" value="https://api.nuget.org/v3/index.json" />' '<add key="folder" value="../feed" />'
expect fail "NuGet could not check every package" \
  ".NET: an audit source without advisories fails (NU1905)" no-audit-data/Sample.csproj ""

# The same with only package sources, which NuGet does not warn about. The folder that a restore puts
# its packages in works as a source.
dotnet_sample source Newtonsoft.Json 13.0.4
dotnet restore "$samples/source/Sample.csproj" --packages "$samples/packages" > /dev/null
dotnet_sample no-advisories Newtonsoft.Json 13.0.4
nuget_config no-advisories '<add key="folder" value="../packages" />'
expect fail "publish security advisories" \
  ".NET: package sources without advisories fail" no-advisories/Sample.csproj ""

mkdir "$samples/no-packages"
echo '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>' \
  > "$samples/no-packages/Sample.csproj"
nuget_config no-packages '<add key="folder" value="../packages" />'
expect pass "No package here has a published security advisory" \
  ".NET: a project without packages passes" no-packages/Sample.csproj ""

# A stand-in for an SDK that is too old, so that it does not have to be installed.
mkdir "$samples/old-sdk"
printf '#!/usr/bin/env bash\necho 7.0.410\n' > "$samples/old-sdk/dotnet"
chmod +x "$samples/old-sdk/dotnet"
PATH="$samples/old-sdk:$PATH" expect fail "needs the .NET 8 SDK or later" \
  ".NET: an SDK that cannot check packages fails" clean/Sample.csproj ""

npm_sample npm
expect fail "has a critical severity advisory: ${minimist}" "npm: a package with an advisory fails" "" npm

npm_sample npm-clean "" 1.2.8
expect pass "No package here has a published security advisory" "npm: a project without findings passes" "" npm-clean

npm_sample npm-accepted "${minimist} The sample never runs."
expect pass "Accepted: ${minimist} (The sample never runs.)" "npm: an accepted finding passes" "" npm-accepted

npm_sample npm-no-reason "${minimist}"
expect fail "needs the advisory's link and then the reason" "npm: accepting a finding without a reason fails" "" npm-no-reason

npm_sample npm-stale "${minimist} The sample never runs." 1.2.8
expect pass "::warning::npm-stale/.npm-audit-ignore accepts ${minimist}, which no longer affects this project" \
  "npm: an accepted finding that no longer applies gives a warning" "" npm-stale

mkdir "$samples/npm-no-lock"
expect fail "npm could not check the packages" "npm: a folder that cannot be checked fails" "" npm-no-lock

npm_sample npm-unreachable "" 1.2.8
echo 'registry=http://localhost:1/' > "$samples/npm-unreachable/.npmrc"
expect fail "npm could not check the packages" "npm: advisories that cannot be read fail" "" npm-unreachable

# Its own copy: cases run at the same time, and two restores of one project would get in each other's way.
dotnet_sample both Newtonsoft.Json 12.0.1
expect fail "Newtonsoft.Json 12.0.1 has a high severity advisory" ".NET and npm in one run: a finding in either fails" \
  both/Sample.csproj npm-accepted

wait
cat "$results"/*.txt
passed="$(cat "$results"/*.txt | grep -c '^ok: ')"
echo "${passed} of ${count} cases passed."
[ "$passed" -eq "$count" ]
