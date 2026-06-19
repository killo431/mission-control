<#
.SYNOPSIS
    Dynamic LLM Router - Routes tasks between MiMo-V2.5 and DeepSeek-V4 based on complexity.
.DESCRIPTION
    Implements the routing matrix from model-router.md. Analyzes task type and routes to
    appropriate model for optimal performance.
.EXAMPLE
    .\model-router.ps1 route "search for auth functions"
    .\model-router.ps1 route "security audit" -ForceDeepSeek
    .\model-router.ps1 status
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('route','status','config','help')]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$Task,

    [switch]$ForceDeepSeek,
    [switch]$ForceMiMo,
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

$Script:ConfigPath = Join-Path $PSScriptRoot "router-config.json"
$Script:LogFile = Join-Path $PSScriptRoot "router-log.json"

function Write-Color {
    param([string]$Text, [string]$Color = $Reset)
    if ($NoColor) { Write-Output $Text } else { Write-Output "$Color$Text$Reset" }
}

function Load-Config {
    if (Test-Path $Script:ConfigPath) {
        Get-Content $Script:ConfigPath -Raw | ConvertFrom-Json
    } else {
        Write-Color "  Config not found at $Script:ConfigPath" $Red
        return $null
    }
}

function Save-Log {
    param($entry)
    $log = @()
    if (Test-Path $Script:LogFile) {
        $log = Get-Content $Script:LogFile -Raw | ConvertFrom-Json
        if ($log -isnot [array]) { $log = @($log) }
    }
    $log += $entry
    $log | Select-Object -Last 100 | ConvertTo-Json -Depth 5 | Set-Content $Script:LogFile -Encoding UTF8
}

# ROUTING MATRIX - Task classification
$Script:RoutingMatrix = @{
    # MiMo-V2.5 tasks (high velocity)
    "search" = @{ model = "mimo-v2.5"; reason = "File search - fast text processing" }
    "find" = @{ model = "mimo-v2.5"; reason = "File finding - filesystem operations" }
    "list" = @{ model = "mimo-v2.5"; reason = "Listing - simple enumeration" }
    "index" = @{ model = "mimo-v2.5"; reason = "Indexing - filesystem operations" }
    "generate" = @{ model = "mimo-v2.5"; reason = "Code generation - boilerplate" }
    "format" = @{ model = "mimo-v2.5"; reason = "Formatting - text processing" }
    "highlight" = @{ model = "mimo-v2.5"; reason = "Syntax highlighting - text processing" }
    "fuzzy" = @{ model = "mimo-v2.5"; reason = "Fuzzy search - text matching" }
    "lint" = @{ model = "mimo-v2.5"; escalation = "deepseek-v4"; reason = "Linting - pattern matching, escalate for complex analysis" }
    "replace" = @{ model = "mimo-v2.5"; reason = "Replace - text substitution" }
    
    # DeepSeek-V4 tasks (deep reasoning)
    "audit" = @{ model = "deepseek-v4"; reason = "Security audit - deep analysis" }
    "security" = @{ model = "deepseek-v4"; reason = "Security analysis - vulnerability detection" }
    "review" = @{ model = "deepseek-v4"; reason = "Code review - architectural analysis" }
    "refactor" = @{ model = "deepseek-v4"; reason = "Refactoring - structural analysis" }
    "optimize" = @{ model = "deepseek-v4"; reason = "Optimization - algorithm analysis" }
    "debug" = @{ model = "deepseek-v4"; reason = "Debugging - logical analysis" }
    "analyze" = @{ model = "deepseek-v4"; reason = "Analysis - deep reasoning" }
    "architect" = @{ model = "deepseek-v4"; reason = "Architecture - structural design" }
    "validate" = @{ model = "deepseek-v4"; reason = "Validation - correctness checking" }
    "complex" = @{ model = "deepseek-v4"; reason = "Complex task - deep reasoning" }
    
    # Escalation triggers
    "error" = @{ model = "deepseek-v4"; reason = "Error analysis - root cause investigation" }
    "fail" = @{ model = "deepseek-v4"; reason = "Failure analysis - debugging" }
    "crash" = @{ model = "deepseek-v4"; reason = "Crash analysis - deep investigation" }
}

function Get-TaskClassification {
    param([string]$TaskText)
    
    $lowerTask = $TaskText.ToLower()
    $classification = @{
        PrimaryModel = "mimo-v2.5"
        Reason = "Default - high velocity tasks"
        Confidence = 0.5
        EscalationTrigger = $null
    }
    
    # Check each keyword in routing matrix
    foreach ($keyword in $Script:RoutingMatrix.Keys) {
        if ($lowerTask -match $keyword) {
            $match = $Script:RoutingMatrix[$keyword]
            $classification.PrimaryModel = $match.model
            $classification.Reason = $match.reason
            $classification.Confidence = 0.8
            
            if ($match.escalation) {
                $classification.EscalationTrigger = $match.escalation
            }
            break
        }
    }
    
    # Check for escalation triggers
    if ($lowerTask -match "error|fail|crash|bug|broken|issue|problem") {
        $classification.PrimaryModel = "deepseek-v4"
        $classification.Reason = "Error/failure detection - deep analysis required"
        $classification.Confidence = 0.9
    }
    
    # Check for complexity indicators
    if ($lowerTask -match "complex|advanced|deep|thorough|complete|full|comprehensive") {
        $classification.PrimaryModel = "deepseek-v4"
        $classification.Reason = "Complexity indicator - deep reasoning required"
        $classification.Confidence = 0.85
    }
    
    $classification
}

function Invoke-Route {
    param([string]$TaskText)
    
    if ([string]::IsNullOrWhiteSpace($TaskText)) {
        Write-Color "  No task specified. Usage: model-router.ps1 route <task>" $Yellow
        return
    }
    
    $config = Load-Config
    if (-not $config) { return }
    
    # Check for force flags
    if ($ForceDeepSeek) {
        $model = "deepseek-v4"
        $reason = "Forced by -ForceDeepSeek flag"
    } elseif ($ForceMiMo) {
        $model = "mimo-v2.5"
        $reason = "Forced by -ForceMiMo flag"
    } else {
        $classification = Get-TaskClassification -Task $TaskText
        $model = $classification.PrimaryModel
        $reason = $classification.Reason
    }
    
    # Get model details
    $modelConfig = $config.models.$model
    
    Write-Color "  Task: $TaskText" $Cyan
    Write-Color "  Model: $model ($($modelConfig.role))" $Green
    Write-Color "  Reason: $reason" $Gray
    Write-Color "  Capabilities: $($modelConfig.capabilities -join ', ')" $Gray
    Write-Color "  Max Tokens: $($modelConfig.max_tokens)" $Gray
    Write-Color "  Temperature: $($modelConfig.temperature)" $Gray
    
    # Log the routing decision
    $logEntry = @{
        timestamp = (Get-Date).ToString("o")
        task = $TaskText
        model = $model
        role = $modelConfig.role
        reason = $reason
        forceDeepSeek = $ForceDeepSeek
        forceMiMo = $ForceMiMo
    }
    Save-Log -entry $logEntry
    
    Write-Output ""
    Write-Color "  Routing to $model for execution..." $Yellow
}

function Show-Status {
    $config = Load-Config
    if (-not $config) { return }
    
    Write-Color "  Model Router Status" $Bold
    Write-Output "  -------------------"
    
    foreach ($modelName in $config.models.PSObject.Properties.Name) {
        $model = $config.models.$modelName
        Write-Color "  $modelName" $Cyan
        Write-Output "    Type: $($model.type)"
        Write-Output "    Role: $($model.role)"
        Write-Output "    Capabilities: $($model.capabilities.Count)"
        Write-Output ""
    }
    
    # Show recent routing log
    if (Test-Path $Script:LogFile) {
        $log = Get-Content $Script:LogFile -Raw | ConvertFrom-Json
        if ($log -is [array]) { $log = $log | Select-Object -Last 5 }
        
        Write-Color "  Recent Routing Decisions" $Bold
        Write-Output "  ------------------------"
        foreach ($entry in $log) {
            Write-Color "    [$($entry.model)] $($entry.task)" $Gray
        }
    }
}

function Show-Config {
    $config = Load-Config
    if (-not $config) { return }
    
    Write-Color "  Router Configuration" $Bold
    Write-Output "  --------------------"
    Write-Output ($config | ConvertTo-Json -Depth 5)
}

function Show-Help {
    $help = @"
$Bold USAGE$Reset
    .\model-router.ps1 <command> [task] [options]

$Bold COMMANDS$Reset
    route       Route a task to the appropriate model
    status      Show model router status
    config      Show full router configuration
    help        Show this help message

$Bold OPTIONS$Reset
    -ForceDeepSeek    Force routing to DeepSeek-V4
    -ForceMiMo        Force routing to MiMo-V2.5
    -NoColor          Disable ANSI color output

$Bold ROUTING MATRIX$Reset
    MiMo-V2.5 (High Velocity):
      search, find, list, index, generate, format, highlight, fuzzy, lint, replace

    DeepSeek-V4 (Deep Reasoning):
      audit, security, review, refactor, optimize, debug, analyze, architect, validate

    Escalation Triggers:
      error, fail, crash, bug, broken, issue, problem, complex, advanced, deep

$Bold EXAMPLES$Reset
    .\model-router.ps1 route "search for auth functions"
    .\model-router.ps1 route "security audit" -ForceDeepSeek
    .\model-router.ps1 route "generate boilerplate" -ForceMiMo
    .\model-router.ps1 status
"@
    Write-Output $help
}

switch ($Command) {
    'help'   { Show-Help }
    'route'  { Invoke-Route -TaskText $Task }
    'status' { Show-Status }
    'config' { Show-Config }
}
