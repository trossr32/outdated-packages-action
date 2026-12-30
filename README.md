# outdated-packages-action
Github action for reporting on outdated and vulnerable dotnet packages in a solution or project, or npm packages in a project directory.

## Overview

This action will run either or both of:

- <a href="https://github.com/dotnet-outdated/dotnet-outdated">dotnet-outdated</a> against a supplied dotnet solution or project
- <a href="https://docs.npmjs.com/cli/commands/npm-outdated">npm outdated</a> against a supplied npm project directory

It can also [check those packages for published security advisories](#vulnerable-packages), and optionally fail the job if there are any.

> [!NOTE]
> The intention of this action is purely to notify of any outdated packages and _not_ to perform any kind of update action.
>
> Reports for any outdated packages found are added as a comment to the pull request used to run this action.
>
> If the action is re-run against a pull request that has already been commented on, the existing comment will be updated.
>
> `v1.7.0`, `v2.0.0` and `v3.x.x` of this action are functionally identical, except `v1.7.0` defaults to using dotnet `8.*.*`, `v2.0.0` defaults to using dotnet `9.*.*` and `v3.x.x` defaults to using dotnet `10.*.*`.
> `v3.x.x` also updates action dependencies to latest major versions (npm update check now uses node 20).

> [!NOTE]
> This action is designed to be used on a pull request. If there is no pull request, e.g. when a workflow is started with `workflow_dispatch`, the reports are added to the job summary instead.

## Inputs

#### `use-dotnet-outdated`

**Optional** - Whether to run dotnet-outdated. Default `false`.

#### `dotnet-solution-or-project-path`

**Optional** - The path to the dotnet solution or project file. Required if `use-dotnet-outdated` is `true`.

#### `dotnet-exclude-packages`

**Optional** - Names of packages to exclude from the check. Optional if `use-dotnet-outdated` is `true`. Space delimited string of package names, e.g. "Microsoft.Extensions.Logging Microsoft.Extensions.Logging.Abstractions"

#### `dotnet-version`

**Optional** - The version of the dotnet SDK to use, e.g. `11.*.*` for .NET 11. Any version that <a href="https://github.com/actions/setup-dotnet">setup-dotnet</a> supports can be used, but `check-vulnerable-packages` needs .NET 8 or later. Default `10.*.*`.

#### `use-npm-outdated`

**Optional** - Whether to run `npm outdated`. Default `false`.

#### `npm-project-directory`

**Optional** - The path to the npm project directory. Default `.`.

#### `check-vulnerable-packages`

**Optional** - Whether to check for packages with a published security advisory. Checks dotnet packages if `use-dotnet-outdated` is `true`, and npm packages if `use-npm-outdated` is `true`. See [vulnerable packages](#vulnerable-packages). Default `false`.

#### `fail-on-vulnerable-packages`

**Optional** - Whether to fail the job if `check-vulnerable-packages` finds a vulnerable package that has not been accepted, or if the check could not be completed. When `false`, findings are only reported. Requires `check-vulnerable-packages` to be `true`. Outdated packages never fail the job. Default `false`.

#### `hide-successful-checks`

**Optional** - When true, don't add a success comment to the PR when checks are successful. Default `false`.

#### `comment-label`

**Optional** - A label used to distinguish this run's PR comment, e.g. a matrix variant name. It is included in the comment's hidden identifier so parallel matrix jobs each update their own comment instead of overwriting one another, and is shown at the top of the comment. If omitted, the npm project directory / dotnet solution path is used to differentiate comments. Default `''`.

## Example github action

outdated.yml
```yaml
name: Outdated package checks

# Run workflow on pull request to the main branch
on:
  pull_request:
    types: [opened, synchronize, reopened]
    branches: [ main ]

env:
  SOLUTION_PATH: 'src/RobGreenEngineering.sln'
  PROJECT_DIR: 'src/RobGreenEngineering'
  EXCLUDE_PACKAGES: 'Microsoft.Extensions.Logging Microsoft.Extensions.Logging.Abstractions'

jobs:
  outdated-packages-check:
    runs-on: ubuntu-latest
    # grant pull request write permission if 'Read and write permissions' is not active for actions in the repository
    permissions:
      pull-requests: write

    steps:
      - uses: trossr32/outdated-packages-action@v4
        with:
          # Whether to run dotnet-outdated. Default is false if not supplied.
          use-dotnet-outdated: true

          # The path to the dotnet solution or project file. Required if use-dotnet-outdated is true.
          dotnet-solution-or-project-path: ${{ env.SOLUTION_PATH }}

          # Names of packages to exclude from the check. Optional if use-dotnet-outdated is true.
          # Space delimited string of package names, e.g. "Microsoft.Extensions.Logging Microsoft.Extensions.Logging.Abstractions"
          dotnet-exclude-packages: ${{ env.EXCLUDE_PACKAGES }}

          # The version of dotnet to use. Default is 10.*.*.
          dotnet-version: '10.*.*'

          # Whether to run npm-update-check-action. Default is false if not supplied.
          use-npm-outdated: true

          # The path to the npm project directory.
          # Default is '.', so only required if the npm project is not the root of the repository.
          npm-project-directory: ${{ env.PROJECT_DIR }}

          # When true, don't add a success comment to the PR when checks are successful. Default is false if not supplied.
          hide-successful-checks: false
```

## Example github action (matrix)

When checking multiple projects/directories in parallel with a matrix, each job posts its own PR comment. Comments are differentiated automatically by `npm-project-directory` / `dotnet-solution-or-project-path`; set `comment-label` to give each comment a friendlier title.

outdated.yml
```yaml
name: Outdated package checks

on:
  pull_request:
    types: [opened, synchronize, reopened]
    branches: [ main ]

jobs:
  outdated-packages-check:
    runs-on: ubuntu-latest
    name: Check outdated packages (${{ matrix.name }})
    permissions:
      pull-requests: write

    strategy:
      fail-fast: false
      matrix:
        include:
          - name: project root
            directory: '.'
          - name: playwright tests
            directory: 'tests/playwright'

    steps:
      - uses: trossr32/outdated-packages-action@v4
        with:
          use-npm-outdated: true
          npm-project-directory: ${{ matrix.directory }}
          # Optional: titles the comment and keeps each variant's comment separate
          comment-label: ${{ matrix.name }}
```

## Vulnerable packages

Set `check-vulnerable-packages` to `true` to look for packages with a published security advisory, and `fail-on-vulnerable-packages` to `true` to fail the job if there are any:

```yaml
name: Package checks

on:
  pull_request:
    branches: [ main ]
  workflow_dispatch:

jobs:
  package-checks:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write

    steps:
      - uses: trossr32/outdated-packages-action@v4
        with:
          use-dotnet-outdated: true
          dotnet-solution-or-project-path: 'src/RobGreenEngineering.sln'
          use-npm-outdated: true
          npm-project-directory: 'src/RobGreenEngineering'
          check-vulnerable-packages: true
          fail-on-vulnerable-packages: true
```

- Every severity counts, and so do packages that are brought in by another package.
- Dotnet packages are checked by <a href="https://learn.microsoft.com/nuget/concepts/auditing-packages">NuGet's audit</a> during a restore, and npm packages by <a href="https://docs.npmjs.com/cli/commands/npm-audit">npm audit</a> against `package-lock.json`.
- Findings are added to the pull request in their own comments, and to the job summary and annotations. The log also shows what brings each package in.
- If the advisories can't be read, or a project does not restore, the check is reported as not completed. It is never reported as having no vulnerable packages.
- If the job fails, it does so in the last step, after all comments have been posted.
- While `check-vulnerable-packages` is `true`, the action restores with `TreatWarningsAsErrors` off, so that a project that sets it is reported on like any other.

### Fixing or accepting a vulnerable package

**Fix it** if there is a version without the advisory. The advisory lists the fixed versions, and the job's log shows what brings the package in, under 'What brings in...'.

- If you reference the package yourself, update it.
- If another package brings it in, update that package. If that does not help, ask for a fixed version of the vulnerable package directly: with a `PackageReference` for dotnet, or with `npm audit fix` or <a href="https://docs.npmjs.com/cli/configuring-npm/package-json#overrides">overrides</a> for npm.

**Accept it** if it can't be fixed yet, or does not affect you. An accepted finding no longer fails the job.

For dotnet, add a `NuGetAuditSuppress` item with the advisory's link to the project file, or to `Directory.Build.props` to cover all projects. Put the reason in a comment. This needs version 8.0.400 or later of the dotnet SDK.

```xml
<ItemGroup>
  <!-- We never parse JSON that we did not write ourselves -->
  <NuGetAuditSuppress Include="https://github.com/advisories/GHSA-5crp-9r3c-p9vr" />
</ItemGroup>
```

For npm, add a `.npm-audit-ignore` file beside `package-lock.json`. Each line has the advisory's link, a space and the reason. Empty lines and lines that start with `#` are skipped.

```
# Accepted security advisories
https://github.com/advisories/GHSA-xvch-5gv4-984h Only used by a build script, with fixed arguments
```

A line without a reason counts as a failure. A line for an advisory that no longer affects the project gives a warning, so that you know to remove it.

## Example output

#### dotnet packages are outdated

![dotnet-outdated](./assets/dotnet-outdated-example.png)

#### dotnet packages up to date

![dotnet-not-outdated](./assets/dotnet-not-outdated-example.png)

#### npm packages are outdated

![npm-outdated](./assets/npm-outdated-example.png)

#### npm packages up to date

![npm-not-outdated](./assets/npm-not-outdated-example.png)

## Credit

This action leverages these projects:

- <a href="https://github.com/dotnet-outdated/dotnet-outdated">dotnet-outdated</a>
- <a href="https://docs.npmjs.com/cli/commands/npm-outdated">npm outdated</a>
- <a href="https://docs.npmjs.com/cli/commands/npm-audit">npm audit</a>
- <a href="https://github.com/actions/setup-dotnet">setup-dotnet</a>

## Contribute
Please [create a pull request](https://github.com/trossr32/outdated-packages-action/compare) and get in touch. Alternatively feel free to [raise an issue](https://github.com/trossr32/outdated-packages-action/issues/new/choose) if you've found a bug or want to suggest a new feature.
