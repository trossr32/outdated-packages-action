#!/usr/bin/env bash
#
# Small sample projects for the tests, some with a package version that has a published advisory.
# Source this file with $samples set to the folder to write them to.
#
# Keep that folder outside the repository. Dependabot would report the samples' old packages as ours if
# they were committed, and the action's own checkout deletes untracked files from the workspace.

# dotnet_sample <folder> <package> <version> [extra project settings] [extra items] [package attributes]
dotnet_sample() {
  mkdir -p "$samples/$1"
  cat > "$samples/$1/Sample.csproj" <<PROJECT
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0</TargetFramework>${4:-}</PropertyGroup>
  <ItemGroup><PackageReference Include="$2" Version="$3" ${6:-}/>${5:-}</ItemGroup>
</Project>
PROJECT
  nuget_config "$1" '<add key="nuget.org" value="https://api.nuget.org/v3/index.json" />'
}

# nuget_config <folder> <package sources> [audit sources]: ignores whatever the machine has configured.
nuget_config() {
  cat > "$samples/$1/nuget.config" <<CONFIG
<configuration>
  <packageSources><clear />$2</packageSources>
  <auditSources><clear />${3:-}</auditSources>
  <packageSourceMapping><clear /></packageSourceMapping>
</configuration>
CONFIG
}

# npm_sample <folder> [line for .npm-audit-ignore] [minimist version]
npm_sample() {
  mkdir -p "$samples/$1"
  echo "{ \"name\": \"sample\", \"version\": \"1.0.0\", \"dependencies\": { \"minimist\": \"${3:-1.2.5}\" } }" > "$samples/$1/package.json"
  (cd "$samples/$1" && npm install --package-lock-only --no-audit --no-fund --silent)
  if [ -n "${2:-}" ]; then printf '# Accepted findings\n\n%s\n' "$2" > "$samples/$1/.npm-audit-ignore"; fi
}
