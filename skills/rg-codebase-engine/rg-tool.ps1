<#
.SYNOPSIS
    Codebase Analysis Engine - ripgrep-powered CLI for code navigation, quality, and mutation.
.DESCRIPTION
    Subcommand-based CLI wrapping ripgrep for search, symbols, linting, complexity analysis, and safe bulk operations.
.EXAMPLE
    .\rg-tool.ps1 search "TODO" ./src
    .\rg-tool.ps1 symbols "authenticate" .
    .\rg-tool.ps1 lint .
    .\rg-tool.ps1 replace "console.log" "// removed" --dry-run
    .\rg-tool.ps1 exec "node {}" "config\.ts" .
    .\rg-tool.ps1 fuzzy "handler" .
    .\rg-tool.ps1 index .
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('search','symbols','fuzzy','lint','replace','exec','index','help')]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$Pattern,

    [Parameter(Position = 2)]
    [string]$Path = ".",

    [string]$With,
    [switch]$DryRun,
    [switch]$NoColor
)

$ESC = [char]27
$Cyan = "$ESC[1;36m"
$Yellow = "$ESC[33m"
$Red = "$ESC[1;31m"
$Green = "$ESC[32m"
$Gray = "$ESC[90m"
$Bold = "$ESC[1m"
$Reset = "$ESC[0m"

function Write-Color {
    param([string]$Text, [string]$Color = $Reset)
    if ($NoColor) { Write-Output $Text } else { Write-Output "$Color$Text$Reset" }
}

function Get-Breadcrumbs {
    param([string]$FilePath)
    ($FilePath -split '[\\/]' | Where-Object { $_ }) -join "$Gray > $Reset"
}

function Ensure-Ripgrep {
    if (-not (Get-Command rg -ErrorAction SilentlyContinue)) {
        Write-Error "ripgrep ('rg') not found in PATH. Install: https://github.com/BurntSushi/ripgrep/releases"
        throw "ripgrep not found"
    }
}

function Show-Help {
    $help = @"
$Bold USAGE$Reset
    .\rg-tool.ps1 <command> [pattern] [path] [options]

$Bold COMMANDS$Reset
    search      Find pattern matches with highlighted output
    symbols     Find declarations (functions, classes, methods, variables)
    fuzzy       Interactive fuzzy search via grid selector
    lint        Scan for anti-patterns and complexity issues
    replace     Bulk find-and-replace across matched files
    exec        Pipe matched files/lines into a shell command
    index       Cache workspace file topology
    help        Show this help message

$Bold OPTIONS$Reset
    -DryRun         Preview changes without writing (replace/exec)
    -With [cmd]     Command template for exec (use {} as file placeholder)
    -NoColor        Disable ANSI color output
    -Path [dir]     Target directory (default: current)

$Bold EXAMPLES$Reset
    .\rg-tool.ps1 search "TODO" ./src
    .\rg-tool.ps1 symbols "login"
    .\rg-tool.ps1 lint .
    .\rg-tool.ps1 replace "debugger" "" --dry-run
    .\rg-tool.ps1 exec "wc -l {}" "\.ts`$"
    .\rg-tool.ps1 fuzzy "handler"
    .\rg-tool.ps1 index .
"@
    Write-Output $help
}

function Invoke-Search {
    param([string]$Pat, [string]$Target)

    if ([string]::IsNullOrWhiteSpace($Pat)) {
        Write-Error "search requires a pattern. Usage: rg-tool.ps1 search [pattern] [path]"
        return
    }

    $results = & rg --line-number --no-heading --color=never $Pat $Target 2>$null
    if (-not $results) {
        Write-Color "No matches found for '$Pat'" $Gray
        return
    }

    foreach ($r in $results) {
        $parts = $r -split ':', 3
        if ($parts.Count -eq 3) {
            $file, $line, $text = $parts
            $breadcrumbs = Get-Breadcrumbs $file
            $highlighted = $text -replace [regex]::Escape($Pat), "$Red$Pat$Reset"
            Write-Color "  $breadcrumbs" $Gray
            Write-Output "  ${Yellow}L:$line${Reset}  $highlighted"
            Write-Output ""
        } elseif ($parts.Count -eq 2) {
            $line, $text = $parts
            $highlighted = $text -replace [regex]::Escape($Pat), "$Red$Pat$Reset"
            Write-Output "  ${Yellow}L:$line${Reset}  $highlighted"
            Write-Output ""
        }
    }
}

function Invoke-Symbols {
    param([string]$Pat, [string]$Target)

    $symbolRegex = if ([string]::IsNullOrWhiteSpace($Pat)) {
        'function\s+\w+|class\s+\w+|def\s+\w+|fn\s+\w+|interface\s+\w+|const\s+\w+\s*=|let\s+\w+\s*=|var\s+\w+\s*='
    } else {
        "function\s+$Pat|class\s+$Pat|def\s+$Pat|fn\s+$Pat|interface\s+$Pat|const\s+$Pat\s*=|let\s+$Pat\s*=|var\s+$Pat\s*=|$Pat\s*\("
    }

    Write-Color "  Searching for symbol declarations..." $Cyan
    & rg --column --line-number --color=always $symbolRegex $Target 2>$null
}

function Invoke-Fuzzy {
    param([string]$Pat, [string]$Target)

    if ([string]::IsNullOrWhiteSpace($Pat)) { $Pat = "." }

    Write-Color "  Loading search results for fuzzy selection..." $Gray

    $all = & rg --column --line-number --no-heading --color=never $Pat $Target 2>$null
    if (-not $all) {
        Write-Color "No matches found." $Gray
        return
    }

    $selected = $all | Out-ConsoleGridView -Title "Fuzzy Search - select a match" -OutputMode Single

    if ($selected) {
        $parts = $selected -split ':', 4
        if ($parts.Count -ge 4) {
            $file, $line, $col, $text = $parts
            Write-Color "`n  Selected:" $Green
            Write-Output "  File: $file"
            Write-Output "  Line: $line  Col: $col"
            Write-Output "  Code: $($text.Trim())"

            if (Get-Command code -ErrorAction SilentlyContinue) {
                & code -g "${file}:${line}:${col}"
            }
        }
    }
}

function Invoke-Lint {
    param([string]$Target)

    Write-Color "  Scanning for anti-patterns..." $Yellow

    $hasIssues = $false

    # Simple anti-patterns
    $antiPatterns = 'console\.log|debugger|TODO|FIXME|HACK'
    $matches1 = & rg --no-config --line-number --no-heading --color=never $antiPatterns $Target 2>$null
    if ($matches1) {
        $hasIssues = $true
        Write-Color "`n  ANTI-PATTERNS" $Bold
        foreach ($m in $matches1) {
            Write-Color "  [WARNING] $m" $Yellow
        }
    }

    # Security patterns
    $securityPatterns = "password\s*=|secret_key|api_key|token\s*="
    $matches2 = & rg --no-config --line-number --no-heading --color=never $securityPatterns $Target 2>$null
    if ($matches2) {
        $hasIssues = $true
        Write-Color "`n  SECURITY ISSUES" $Bold
        foreach ($m in $matches2) {
            Write-Color "  [CRITICAL] $m" $Red
        }
    }

    # Complexity patterns - search for nested ifs/fors separately to avoid catastrophic backtracking
    $complexIf = & rg --no-config --line-number --no-heading --color=never 'if\s*\(' $Target 2>$null
    $complexFor = & rg --no-config --line-number --no-heading --color=never 'for\s*\(' $Target 2>$null
    $complexMatches = @()
    if ($complexIf) {
        $complexMatches += $complexIf | Where-Object { ($_ -split 'if\s*\(').Count -ge 4 }
    }
    if ($complexFor) {
        $complexMatches += $complexFor | Where-Object { ($_ -split 'for\s*\(').Count -ge 4 }
    }
    if ($complexMatches) {
        $hasIssues = $true
        Write-Color "`n  COMPLEXITY WARNINGS" $Bold
        foreach ($m in $complexMatches) {
            Write-Color "  [COMPLEX] $m" $Yellow
        }
    }

    if (-not $hasIssues) {
        Write-Color "  No issues detected." $Green
    }
}

function Invoke-Replace {
    param([string]$Pat, [string]$Sub, [string]$Target)

    if ([string]::IsNullOrWhiteSpace($Pat)) {
        Write-Error "replace requires a pattern. Usage: rg-tool.ps1 replace [find] [replacement] [path]"
        return
    }

    $targetFiles = & rg -l $Pat $Target 2>$null
    if (-not $targetFiles) {
        Write-Color "No files contain '$Pat'." $Gray
        return
    }

    Write-Color "  Files to modify:" $Cyan
    $targetFiles | ForEach-Object { Write-Output "    $_" }
    Write-Output ""

    if ($DryRun) {
        Write-Color "  DRY RUN - no files will be modified" $Yellow
        Write-Output ""
        foreach ($file in $targetFiles) {
            $hits = & rg -n $Pat $file 2>$null
            if ($hits) {
                Write-Color "  $file" $Bold
                foreach ($h in $hits) {
                    $parts = $h -split ':', 2
                    if ($parts.Count -ge 2) {
                        $num, $rest = $parts
                        $preview = $rest -replace [regex]::Escape($Pat), "$Red$Pat$Reset"
                        Write-Output "    L$num  $preview"
                    }
                }
            }
        }
        return
    }

    Write-Color "  Applying replace across $($targetFiles.Count) file(s)..." $Yellow
    foreach ($file in $targetFiles) {
        try {
            $content = Get-Content $file -Raw
            $newContent = $content -replace $Pat, $Sub
            if ($content -ne $newContent) {
                Set-Content $file -Value $newContent -NoNewline
                Write-Color "    Updated: $file" $Green
            }
        } catch {
            Write-Color "    Failed: $file - $($_.Exception.Message)" $Red
        }
    }
    Write-Color "  Done." $Green
}

function Invoke-Exec {
    param([string]$Pat, [string]$Template, [string]$Target)

    if ([string]::IsNullOrWhiteSpace($Pat)) {
        Write-Error "exec requires a pattern. Usage: rg-tool.ps1 exec [pattern] -With 'command {}'"
        return
    }

    if ([string]::IsNullOrWhiteSpace($Template)) {
        Write-Error "exec requires -With parameter. Usage: rg-tool.ps1 exec [pattern] -With 'command {}'"
        return
    }

    $targetFiles = & rg -l $Pat $Target 2>$null
    if (-not $targetFiles) {
        Write-Color "No files match '$Pat'." $Gray
        return
    }

    Write-Color "  Executing on $($targetFiles.Count) file(s)..." $Cyan

    if ($DryRun) {
        Write-Color "  DRY RUN - commands that would execute:" $Yellow
        foreach ($file in $targetFiles) {
            $cmd = $Template -replace '\{\}', $file
            Write-Output "    $cmd"
        }
        return
    }

    foreach ($file in $targetFiles) {
        $cmd = $Template -replace '\{\}', $file
        Write-Color "  > $cmd" $Gray
        try {
            Invoke-Expression $cmd
        } catch {
            Write-Color "    Error: $($_.Exception.Message)" $Red
        }
    }
}

function Invoke-Index {
    param([string]$Target)

    $indexPath = Join-Path $Target ".rg_workspace_index.txt"

    if (Test-Path $indexPath) {
        $existing = (Get-Content $indexPath).Count
        Write-Color "  Index already exists with $existing files. Overwrite?" $Yellow
        $confirm = Read-Host "  [y/N]"
        if ($confirm -ne 'y') { return }
    }

    Write-Color "  Indexing workspace..." $Cyan
    $files = & rg --files $Target 2>$null
    if ($files) {
        $files | Set-Content $indexPath
        $count = (Get-Content $indexPath).Count
        Write-Color "  Indexed $count files to $indexPath" $Green
    } else {
        # Fallback: use Get-ChildItem
        $files = Get-ChildItem -Path $Target -Recurse -File -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName
        if ($files) {
            $files | Set-Content $indexPath
            $count = (Get-Content $indexPath).Count
            Write-Color "  Indexed $count files to $indexPath" $Green
        } else {
            Write-Color "  No files found to index" $Yellow
        }
    }
}

Ensure-Ripgrep

switch ($Command) {
    'help'    { Show-Help }
    'search'  { Invoke-Search -Pat $Pattern -Target $Path }
    'symbols' { Invoke-Symbols -Pat $Pattern -Target $Path }
    'fuzzy'   { Invoke-Fuzzy -Pat $Pattern -Target $Path }
    'lint'    { 
        # lint doesn't use Pattern - if Pattern is set, treat it as Path
        $target = if ($Pattern) { $Pattern } else { $Path }
        Invoke-Lint -Target $target 
    }
    'replace' { Invoke-Replace -Pat $Pattern -Sub $With -Target $Path }
    'exec'    { Invoke-Exec -Pat $Pattern -Template $With -Target $Path }
    'index'   { Invoke-Index -Target $Path }
}
