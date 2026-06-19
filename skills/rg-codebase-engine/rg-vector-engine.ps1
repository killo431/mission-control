<#
.SYNOPSIS
    Semantic Vector Engine - local embedding cache + incremental indexing + coherence validation.
.DESCRIPTION
    Extends rg-tool.ps1 with vector search capabilities. Handles caching, incremental updates,
    and validates that sliding-window chunks preserve semantic boundaries.
.EXAMPLE
    .\rg-vector-engine.ps1 index ./src
    .\rg-vector-engine.ps1 search "authentication flow" ./src
    .\rg-vector-engine.ps1 search "query" ./src -Deep
    .\rg-vector-engine.ps1 validate ./src
    .\rg-vector-engine.ps1 stats
#>
# Planned: LightRAG integration for deep semantic search across knowledge graphs.
# When -Deep is enabled, Invoke-DeepSearch will provide graph-aware retrieval
# that captures relationships between code entities beyond chunk-level similarity.
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('index','search','validate','stats','clean','help')]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$Query,

    [Parameter(Position = 2)]
    [string]$Path = ".",

    [int]$WindowSize = 60,
    [int]$OverlapSize = 10,
    [switch]$ForceReindex,
    [switch]$NoColor,
    [switch]$Deep
)

$ESC = [char]27
$Cyan = "$ESC[1;36m"
$Yellow = "$ESC[33m"
$Red = "$ESC[1;31m"
$Green = "$ESC[32m"
$Gray = "$ESC[90m"
$Bold = "$ESC[1m"
$Reset = "$ESC[0m"

$Script:DBPath = Join-Path $PSScriptRoot ".rg_semantic_db.json"
$Script:CachePath = Join-Path $PSScriptRoot ".rg_embedding_cache.json"

function Write-Color {
    param([string]$Text, [string]$Color = $Reset)
    if ($NoColor) { Write-Output $Text } else { Write-Output "$Color$Text$Reset" }
}

function Get-FileHash {
    param([string]$FilePath)
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = $sha.ComputeHash($bytes)
    ($hash | ForEach-Object { $_.ToString("x2") }) -join ""
}

function Load-Database {
    if (Test-Path $Script:DBPath) {
        Get-Content $Script:DBPath -Raw | ConvertFrom-Json
    } else {
        [PSCustomObject]@{
            files = [PSCustomObject]@{}
            metadata = [PSCustomObject]@{ version = "1.0"; created = (Get-Date).ToString("o") }
        }
    }
}

function Save-Database {
    param($db)
    $db | ConvertTo-Json -Depth 10 | Set-Content $Script:DBPath -Encoding UTF8
}

function Load-Cache {
    if (Test-Path $Script:CachePath) {
        Get-Content $Script:CachePath -Raw | ConvertFrom-Json
    } else {
        [PSCustomObject]@{ embeddings = [PSCustomObject]@{} }
    }
}

function Save-Cache {
    param($cache)
    $cache | ConvertTo-Json -Depth 10 | Set-Content $Script:CachePath -Encoding UTF8
}

$Script:IgnorePatterns = @()

function Load-IgnorePatterns {
    param([string]$Target)

    $Script:IgnorePatterns = @()
    $rgignorePath = Join-Path $Target ".rgignore"

    if (-not (Test-Path $rgignorePath)) {
        return
    }

    $lines = Get-Content $rgignorePath -ErrorAction SilentlyContinue
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed -eq "" -or $trimmed.StartsWith("#")) { continue }
        $Script:IgnorePatterns += $trimmed
    }

    if ($Script:IgnorePatterns.Count -gt 0) {
        Write-Color "  Loaded $($Script:IgnorePatterns.Count) ignore patterns from .rgignore" $Gray
    }
}

function Test-FileIgnored {
    param([string]$FilePath, [string]$Target)

    if ($Script:IgnorePatterns.Count -eq 0) { return $false }

    $relativePath = $FilePath.Replace((Resolve-Path $Target -ErrorAction SilentlyContinue), "").TrimStart('\', '/').Replace('\', '/')

    foreach ($pattern in $Script:IgnorePatterns) {
        $pat = $pattern.TrimEnd('/')

        if ($pattern.EndsWith("/")) {
            $dirParts = $relativePath -split '/'
            $dirPath = ($dirParts[0..($dirParts.Count - 2)] -join '/')
            if ($relativePath -like "$pat/*" -or $dirPath -eq $pat -or $relativePath.StartsWith("$pat/")) {
                return $true
            }
        }
        elseif ($pattern.Contains("*")) {
            $fileName = Split-Path $relativePath -Leaf
            if ($fileName -like $pat -or $relativePath -like $pat) {
                return $true
            }
        }
        else {
            $fileName = Split-Path $relativePath -Leaf
            $dirParts = $relativePath -split '/'
            if ($fileName -eq $pat -or $relativePath -eq $pat -or ($dirParts.Count -gt 1 -and $relativePath -like "*/$pat")) {
                return $true
            }
        }
    }

    $false
}

# ISSUE 3 FIX: Semantic coherence validation
function Test-ChunkCoherence {
    param([string]$Content, [string]$Language)

    $violations = @()

    $openBraces = ([regex]::Matches($Content, '\{')).Count
    $closeBraces = ([regex]::Matches($Content, '\}')).Count
    if ($openBraces -ne $closeBraces) {
        $violations += "Unbalanced braces: $openBraces open, $closeBraces close"
    }

    $openParens = ([regex]::Matches($Content, '\(')).Count
    $closeParens = ([regex]::Matches($Content, '\)')).Count
    if ($openParens -ne $closeParens) {
        $violations += "Unbalanced parentheses: $openParens open, $closeParens close"
    }

    $openBrackets = ([regex]::Matches($Content, '\[')).Count
    $closeBrackets = ([regex]::Matches($Content, '\]')).Count
    if ($openBrackets -ne $closeBrackets) {
        $violations += "Unbalanced brackets: $openBrackets open, $closeBrackets close"
    }

    $lines = $Content -split "`n"
    $lastLine = $lines[-1].Trim()
    $functionPatterns = @('function\s+\w+', 'def\s+\w+', 'fn\s+\w+', 'class\s+\w+', 'interface\s+\w+', 'const\s+\w+\s*=\s*\(', 'export\s+default\s+function')
    $isMidDefinition = $false
    foreach ($pat in $functionPatterns) {
        if ($lastLine -match $pat) {
            # Check if this is a complete one-liner (has opening AND closing braces on same line)
            $opens = ([regex]::Matches($lastLine, '\{')).Count
            $closes = ([regex]::Matches($lastLine, '\}')).Count
            # Only flag as mid-definition if opens > closes (definition started but not closed)
            if ($opens -gt $closes) {
                $isMidDefinition = $true
                break
            }
        }
    }
    if ($isMidDefinition) {
        $violations += "Chunk ends mid-function/class definition"
    }

    $commentStarts = ([regex]::Matches($Content, '/\*')).Count
    $commentEnds = ([regex]::Matches($Content, '\*/')).Count
    if ($commentStarts -ne $commentEnds) {
        $violations += "Unclosed block comment"
    }

    @{
        Valid = ($violations.Count -eq 0)
        Violations = $violations
    }
}

function Get-CodeLanguage {
    param([string]$FilePath)
    $ext = [System.IO.Path]::GetExtension($FilePath).ToLower()
    switch ($ext) {
        { $_ -in '.py' }         { return 'python' }
        { $_ -in '.js','.jsx' }  { return 'javascript' }
        { $_ -in '.ts','.tsx' }  { return 'typescript' }
        { $_ -in '.ps1','.psm1' }{ return 'powershell' }
        { $_ -in '.go' }         { return 'go' }
        { $_ -in '.rs' }         { return 'rust' }
        { $_ -in '.java','.cs' } { return 'csharp' }
        { $_ -in '.rb' }         { return 'ruby' }
        { $_ -in '.php' }        { return 'php' }
        default                  { return 'unknown' }
    }
}

function Find-LanguageBoundaries {
    param([string]$Content, [string]$Language)
    $lines = $Content -split "`n"
    $boundaries = @(0)
    $inString = $false
    $stringChar = ''
    $inLineComment = $false
    $inBlockComment = $false
    $braceDepth = 0

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        $trimmed = $line.TrimStart()
        $indent = $line.Length - $line.TrimStart().Length
        $isDef = $false

        # Track brace depth for better boundary detection
        foreach ($ch in $line.ToCharArray()) {
            if ($ch -eq '{') { $braceDepth++ }
            if ($ch -eq '}') { $braceDepth-- }
        }

        if ($Language -eq 'python') {
            $isDef = ($trimmed -match '^\s*(def|class|async\s+def)\s+\w+') -and ($indent -eq 0)
        } elseif ($Language -eq 'go') {
            $isDef = ($trimmed -match '^\s*func\s+') -and ($indent -eq 0)
        } elseif ($Language -eq 'rust') {
            $isDef = ($trimmed -match '^\s*(pub\s+)?(fn|struct|enum|impl|trait)\s+') -and ($indent -eq 0)
        } elseif ($Language -in @('javascript','typescript')) {
            $isDef = ($trimmed -match '^\s*(export\s+)?(default\s+)?(async\s+)?function\s+') -and ($indent -eq 0)
            if (-not $isDef) {
                $isDef = ($trimmed -match '^\s*(export\s+)?(default\s+)?class\s+') -and ($indent -eq 0)
            }
            if (-not $isDef) {
                $isDef = ($trimmed -match '^\s*(const|let|var)\s+\w+\s*=\s*(async\s+)?\(') -and ($indent -eq 0)
            }
        } elseif ($Language -in @('powershell','csharp','ruby','php')) {
            $isDef = ($trimmed -match '^\s*function\s+') -and ($indent -eq 0)
            if (-not $isDef) {
                $isDef = ($trimmed -match '^\s*(class|interface)\s+') -and ($indent -eq 0)
            }
        } else {
            $isDef = ($trimmed -match '^\s*(function|def|class|interface|struct)\s+') -and ($indent -eq 0)
        }

        # Also break at top-level brace closings (function/class end)
        if ($braceDepth -eq 0 -and $i -gt 0 -and $line.Trim() -eq '}') {
            $inLineComment = $false
            $inBlockComment = $false
            $inString = $false
            $boundaries += $i
        }

        if ($isDef -and $i -gt 0) {
            $inLineComment = $false
            $inBlockComment = $false
            $inString = $false
            $boundaries += $i
        }
    }

    $boundaries += $lines.Count
    $boundaries
}

function Find-FunctionEnd {
    param([string[]]$Lines, [int]$Start, [int]$Window)
    $end = [Math]::Min($Start + $Window, $Lines.Count)
    $depth = 0
    $inString = $false
    $stringChar = ''
    $inBlockComment = $false
    $foundOpen = $false

    for ($i = $Start; $i -lt $end; $i++) {
        $line = $Lines[$i]
        $j = 0
        while ($j -lt $line.Length) {
            $ch = $line[$j]
            if ($inBlockComment) {
                if ($ch -eq '*' -and ($j + 1) -lt $line.Length -and $line[$j + 1] -eq '/') {
                    $inBlockComment = $false; $j += 2; continue
                }
            } elseif ($inString) {
                if ($ch -eq '\') { $j += 2; continue }
                if ($ch -eq $stringChar) { $inString = $false }
            } else {
                if ($ch -eq '/' -and ($j + 1) -lt $line.Length -and $line[$j + 1] -eq '*') {
                    $inBlockComment = $true; $j += 2; continue
                }
                if ($ch -eq '/' -and ($j + 1) -lt $line.Length -and $line[$j + 1] -eq '/') { break }
                if ($ch -eq '#') { break }
                if ($ch -in @('"',"'",'`')) { $inString = $true; $stringChar = $ch; $j++; continue }
                if ($ch -eq '{') { $depth++; $foundOpen = $true }
                if ($ch -eq '}') {
                    $depth--
                    if ($foundOpen -and $depth -eq 0) {
                        $trimmed = $Lines[$i].TrimStart()
                        $col = $Lines[$i].Length - $Lines[$i].TrimStart().Length
                        if ($col -eq 0) {
                            if (($i + 1) -lt $Lines.Count) {
                                $nextTrim = $Lines[$i + 1].TrimStart()
                                if ($nextTrim -eq '' -or $nextTrim -match '^\s*(function|def|class|interface|struct|export|const|let|var|pub|async)\s') {
                                    return $i
                                }
                            } else {
                                return $i
                            }
                        }
                    }
                }
            }
            $j++
        }
    }
    $end - 1
}

# ISSUE 1 & 2 FIX: Caching + incremental updates
function Get-ChangedFiles {
    param($db, [string]$Target)

    $allFiles = @()
    
    # Try rg first, fall back to Get-ChildItem
    try {
        $rgResult = & rg --files $Target 2>$null
        if ($LASTEXITCODE -eq 0 -and $rgResult) {
            $allFiles = $rgResult | Where-Object { $_ -match '\.(ps1|psm1|js|ts|jsx|tsx|py|go|rs|java|cs|cpp|c|h|rb|php|swift|kt)$' }
        }
    } catch {
        Write-Color "  rg failed, using Get-ChildItem fallback" $Yellow
    }

    if (-not $allFiles -or $allFiles.Count -eq 0) {
        # Fallback: use Get-ChildItem with error handling for permission issues
        $allFiles = @()
        
        # Check if Target is a file or directory
        $item = Get-Item $Target -ErrorAction SilentlyContinue
        if ($item -and $item.PSIsContainer) {
            # Target is a directory - recurse
            Get-ChildItem -Path $Target -Recurse -File -ErrorAction SilentlyContinue | 
                Where-Object { $_.Name -match '\.(ps1|psm1|js|ts|jsx|tsx|py|go|rs|java|cs|cpp|c|h|rb|php|swift|kt)$' } |
                ForEach-Object { $allFiles += $_.FullName }
        } elseif ($item) {
            # Target is a file - just use it directly
            if ($item.Name -match '\.(ps1|psm1|js|ts|jsx|tsx|py|go|rs|java|cs|cpp|c|h|rb|php|swift|kt)$') {
                $allFiles += $item.FullName
            }
        }
    }

    Write-Color "  Found $($allFiles.Count) files to process" $Gray

    if ($Script:IgnorePatterns.Count -gt 0) {
        $filteredFiles = @()
        foreach ($file in $allFiles) {
            if (-not (Test-FileIgnored -FilePath $file -Target $Target)) {
                $filteredFiles += $file
            }
        }
        $excludedCount = $allFiles.Count - $filteredFiles.Count
        if ($excludedCount -gt 0) {
            Write-Color "  Excluded $excludedCount files by .rgignore patterns" $Gray
        }
        $allFiles = $filteredFiles
    }

    $changed = @()
    $unchanged = @()
    $newFiles = @()

    foreach ($file in $allFiles) {
        if (-not $file) { 
            Write-Color "    Skipping null file" $Yellow
            continue 
        }
        
        $currentHash = Get-FileHash $file
        $lastWrite = (Get-Item $file -ErrorAction SilentlyContinue).LastWriteTimeUtc.ToString("o")

        if ($db.files.PSObject.Properties.Name -contains $file) {
            $stored = $db.files.$file
            if ($stored.hash -ne $currentHash -or $ForceReindex) {
                $changed += @{ Path = $file; Hash = $currentHash; LastWrite = $lastWrite }
            } else {
                $unchanged += $file
            }
        } else {
            $newFiles += @{ Path = $file; Hash = $currentHash; LastWrite = $lastWrite }
        }
    }

    Write-Color "  Changed: $($changed.Count), New: $($newFiles.Count), Unchanged: $($unchanged.Count)" $Gray

    @{
        Changed = $changed
        New = $newFiles
        Unchanged = $unchanged
        Deleted = @()
    }
}

function Split-CodeIntoChunks {
    param([string]$Content, [int]$Window, [int]$Overlap, [string]$FilePath)

    if (-not $FilePath) { $FilePath = '' }
    $lines = $Content -split "`n"
    $lang = Get-CodeLanguage -FilePath $FilePath
    $boundaries = Find-LanguageBoundaries -Content $Content -Language $lang
    $chunks = @()

    if ($boundaries.Count -le 2) {
        $i = 0
        while ($i -lt $lines.Count) {
            $end = [Math]::Min($i + $Window, $lines.Count)
            $chunk = ($lines[$i..($end - 1)] -join "`n")
            $coherence = Test-ChunkCoherence -Content $chunk
            if (-not $coherence.Valid) {
                Write-Color "  [WARN] Chunk at line $i has coherence issues:" $Yellow
                $coherence.Violations | ForEach-Object { Write-Color "    - $_" $Yellow }
            }
            $chunks += @{ StartLine = $i + 1; EndLine = $end; Content = $chunk; Coherent = $coherence.Valid; Violations = $coherence.Violations }
            $i += ($Window - $Overlap)
        }
        return $chunks
    }

    for ($b = 0; $b -lt ($boundaries.Count - 1); $b++) {
        $start = $boundaries[$b]
        $nextStart = $boundaries[$b + 1]
        $chunkSize = $nextStart - $start

        if ($chunkSize -le $Window) {
            $chunk = ($lines[$start..($nextStart - 1)] -join "`n")
            $coherence = Test-ChunkCoherence -Content $chunk
            if (-not $coherence.Valid) {
                Write-Color "  [WARN] Chunk at line $start has coherence issues:" $Yellow
                $coherence.Violations | ForEach-Object { Write-Color "    - $_" $Yellow }
            }
            $chunks += @{ StartLine = $start + 1; EndLine = $nextStart; Content = $chunk; Coherent = $coherence.Valid; Violations = $coherence.Violations }
        } else {
            $cursor = $start
            $retries = 0
            while ($cursor -lt $nextStart -and $retries -lt 5) {
                $available = $nextStart - $cursor
                $win = [Math]::Min($Window, $available)
                $endLine = Find-FunctionEnd -Lines $lines -Start $cursor -Window $win
                $endLine = [Math]::Min($endLine, $nextStart - 1)
                if ($endLine -le $cursor) { $endLine = [Math]::Min($cursor + $Window, $nextStart) }
                if ($endLine -ge $lines.Count) { $endLine = $lines.Count - 1 }
                $chunk = ($lines[$cursor..$endLine] -join "`n")
                $coherence = Test-ChunkCoherence -Content $chunk
                if (-not $coherence.Valid) {
                    Write-Color "  [WARN] Chunk at line $cursor has coherence issues:" $Yellow
                    $coherence.Violations | ForEach-Object { Write-Color "    - $_" $Yellow }
                }
                $chunks += @{ StartLine = $cursor + 1; EndLine = $endLine + 1; Content = $chunk; Coherent = $coherence.Valid; Violations = $coherence.Violations }
                $cursor = $endLine + 1
                $retries++
            }
            if ($cursor -lt $nextStart) {
                $chunk = ($lines[$cursor..($nextStart - 1)] -join "`n")
                $coherence = Test-ChunkCoherence -Content $chunk
                if (-not $coherence.Valid) {
                    Write-Color "  [WARN] Chunk at line $cursor has coherence issues:" $Yellow
                    $coherence.Violations | ForEach-Object { Write-Color "    - $_" $Yellow }
                }
                $chunks += @{ StartLine = $cursor + 1; EndLine = $nextStart; Content = $chunk; Coherent = $coherence.Valid; Violations = $coherence.Violations }
            }
        }
    }

    $chunks
}

function Compute-SimpleEmbedding {
    param([string]$Text)

    $words = $Text.ToLower() -split '\W+' | Where-Object { $_.Length -gt 2 }
    $vocab = @{}
    foreach ($w in $words) {
        if ($vocab.ContainsKey($w)) { $vocab[$w]++ } else { $vocab[$w] = 1 }
    }

    $features = @{}
    foreach ($w in $vocab.Keys) {
        $wordStr = [string]$w
        $hash = 0
        foreach ($char in $wordStr.ToCharArray()) {
            $hash = ($hash * 31 + [int]$char) % 1024
        }
        $features[$hash] = $vocab[$w]
    }

    $vector = @(0) * 128
    foreach ($k in $features.Keys) {
        $idx = [int]$k % 128
        $vector[$idx] += $features[$k]
    }

    $norm = 0
    foreach ($v in $vector) { $norm += $v * $v }
    $norm = [Math]::Sqrt($norm)
    if ($norm -gt 0) {
        $vector = $vector | ForEach-Object { $_ / $norm }
    }

    $vector
}

function Compute-DotProduct {
    param([float[]]$A, [float[]]$B)

    $dot = 0.0
    for ($i = 0; $i -lt [Math]::Min($A.Count, $B.Count); $i++) {
        $dot += $A[$i] * $B[$i]
    }
    $dot
}

function Invoke-DeepSearch {
    param([string]$SearchQuery, [string]$Target)

    Write-Color "  [PLANNED] LightRAG integration for deep semantic search" $Yellow
    Write-Output ""
    Write-Color "  This feature will provide graph-aware retrieval that captures" $Gray
    Write-Color "  relationships between code entities (functions, classes, modules)" $Gray
    Write-Color "  beyond chunk-level similarity. Planned capabilities:" $Gray
    Write-Output ""
    Write-Color "    - Entity extraction and relationship mapping" $Gray
    Write-Color "    - Knowledge graph construction from code structure" $Gray
    Write-Color "    - Multi-hop traversal for complex queries" $Gray
    Write-Color "    - Context-aware ranking using graph topology" $Gray
    Write-Output ""
    Write-Color "  For now, use: rg-vector-engine.ps1 search `"$SearchQuery`"" $Cyan
}

function Invoke-Index {
    param([string]$Target)

    $db = Load-Database
    $cache = Load-Cache
    Load-IgnorePatterns -Target $Target

    Write-Color "  Analyzing workspace for changes..." $Cyan
    $diff = Get-ChangedFiles -db $db -Target $Target

    Write-Color "  Diff result: $($diff | ConvertTo-Json -Compress)" $Gray

    $toProcess = @()
    if ($diff.Changed) { $toProcess += $diff.Changed }
    if ($diff.New) { $toProcess += $diff.New }
    
    Write-Color "  To process: $($toProcess.Count) files" $Gray
    
    $totalChunks = 0
    $totalCoherent = 0
    $totalIncoherent = 0

    if ($toProcess.Count -eq 0) {
        Write-Color "  No changes detected. Index is up to date." $Green
        return
    }

    $fileCount = $toProcess.Count
    $currentFile = 0

    Write-Color "  Processing $fileCount file(s)..." $Yellow

    foreach ($file in $toProcess) {
        $currentFile++
        $filePath = $null
        $fileHash = $null
        $fileLastWrite = $null
        
        if ($file -is [hashtable] -and $file.ContainsKey('Path')) {
            $filePath = $file.Path
            $fileHash = $file.Hash
            $fileLastWrite = $file.LastWrite
        } elseif ($file -is [string]) {
            $filePath = $file
            $fileHash = Get-FileHash $file
            $fileLastWrite = (Get-Item $file -ErrorAction SilentlyContinue).LastWriteTimeUtc.ToString("o")
        }
        
        if (-not $filePath) { 
            Write-Color "    Skipping null file path" $Yellow
            continue 
        }
        
        $relativePath = $filePath.Replace((Resolve-Path $Target -ErrorAction SilentlyContinue), "").TrimStart('\', '/')
        if (-not $relativePath -or $relativePath -eq $filePath) {
            $relativePath = $filePath
        }

        $percentComplete = [Math]::Round(($currentFile / $fileCount) * 100)
        Write-Progress -Activity "Indexing files" -Status "$relativePath ($currentFile of $fileCount)" -PercentComplete $percentComplete -Id 1
        Write-Color "    [$currentFile/$fileCount] $relativePath" $Gray

        $content = Get-Content $filePath -Raw -ErrorAction SilentlyContinue
        if (-not $content) { 
            Write-Color "    Skipping empty file" $Yellow
            continue 
        }

        $chunks = Split-CodeIntoChunks -Content $content -Window $WindowSize -Overlap $OverlapSize -FilePath $filePath

        $chunkData = @()
        foreach ($chunk in $chunks) {
            $embedding = Compute-SimpleEmbedding -Text $chunk.Content
            $chunkData += @{
                StartLine = $chunk.StartLine
                EndLine = $chunk.EndLine
                Coherent = $chunk.Coherent
                Violations = $chunk.Violations
                Embedding = $embedding
                Preview = ($chunk.Content -split "`n")[0..2] -join " "
            }
            $totalChunks++
            if ($chunk.Coherent) { $totalCoherent++ } else { $totalIncoherent++ }
        }

        $fileData = @{
            Hash = $fileHash
            LastWrite = $fileLastWrite
            IndexedAt = (Get-Date).ToString("o")
            ChunkCount = $chunks.Count
            Chunks = $chunkData
        }
        $db.files | Add-Member -NotePropertyName $filePath -NotePropertyValue $fileData -Force
        $cache.embeddings | Add-Member -NotePropertyName $filePath -NotePropertyValue $chunkData -Force
    }

    Write-Progress -Activity "Indexing files" -Completed -Id 1

    Save-Database -db $db
    Save-Cache -cache $cache

    Write-Output ""
    Write-Color "  Index complete:" $Green
    Write-Color "    Files processed: $fileCount" $Green
    Write-Color "    Total chunks: $totalChunks" $Green
    Write-Color "    Coherent: $totalCoherent" $Green
    if ($totalIncoherent -gt 0) {
        Write-Color "    Incoherent: $totalIncoherent (review recommended)" $Yellow
    }
}

function Invoke-VectorSearch {
    param([string]$SearchQuery, [string]$Target)

    $db = Load-Database
    $cache = Load-Cache

    $queryEmbedding = Compute-SimpleEmbedding -Text $SearchQuery

    $results = @()

    foreach ($filePath in $db.files.PSObject.Properties.Name) {
        $fileData = $db.files.$filePath
        foreach ($chunk in $fileData.Chunks) {
            $similarity = Compute-DotProduct -A $queryEmbedding -B $chunk.Embedding
            $results += @{
                File = $filePath
                StartLine = $chunk.StartLine
                EndLine = $chunk.EndLine
                Similarity = $similarity
                Preview = $chunk.Preview
                Coherent = $chunk.Coherent
            }
        }
    }

    $sorted = $results | Sort-Object { $_.Similarity } -Descending | Select-Object -First 20

    if ($sorted.Count -eq 0) {
        Write-Color "No matches found. Try running: rg-vector-engine.ps1 index $Target" $Gray
        return
    }

    Write-Color "  Top results for: '$SearchQuery'" $Cyan
    Write-Output ""

    $rank = 1
    foreach ($r in $sorted) {
        $score = [Math]::Round($r.Similarity, 4)
        $status = if ($r.Coherent) { "+" } else { "?" }
        Write-Color "  [$rank] $status Score: $score" $Green
        Write-Color "      File: $($r.File)" $Gray
        Write-Color "      Lines: $($r.StartLine)-$($r.EndLine)" $Yellow
        foreach ($line in $r.Preview) {
            Write-Output "        $($line.Trim())"
        }
        Write-Output ""
        $rank++
    }
}

function Invoke-Validate {
    param([string]$Target)

    $db = Load-Database
    $totalChunks = 0
    $totalValid = 0
    $totalInvalid = 0
    $issues = @()

    Write-Color "  Validating chunk coherence across index..." $Cyan

    foreach ($filePath in $db.files.PSObject.Properties.Name) {
        $fileData = $db.files.$filePath
        foreach ($chunk in $fileData.Chunks) {
            $totalChunks++
            if ($chunk.Coherent) {
                $totalValid++
            } else {
                $totalInvalid++
                $issues += @{
                    File = $filePath
                    StartLine = $chunk.StartLine
                    EndLine = $chunk.EndLine
                    Violations = $chunk.Violations
                }
            }
        }
    }

    Write-Output ""
    Write-Color "  Validation Results:" $Bold
    Write-Color "    Total chunks: $totalChunks" $Green
    Write-Color "    Valid: $totalValid" $Green
    if ($totalInvalid -gt 0) {
        Write-Color "    Invalid: $totalInvalid" $Red
        Write-Output ""
        Write-Color "  Issues:" $Red
        foreach ($issue in $issues) {
            Write-Color "    $($issue.File):$($issue.StartLine)-$($issue.EndLine)" $Yellow
            foreach ($v in $issue.Violations) {
                Write-Output "      - $v"
            }
        }
    } else {
        Write-Color "    All chunks pass coherence validation" $Green
    }
}

function Invoke-Stats {
    $db = Load-Database

    $totalFiles = $db.files.PSObject.Properties.Name.Count
    $totalChunks = 0
    $totalCoherent = 0
    $totalSize = 0

    foreach ($filePath in $db.files.PSObject.Properties.Name) {
        $fileData = $db.files.$filePath
        $totalChunks += $fileData.ChunkCount
        foreach ($chunk in $fileData.Chunks) {
            if ($chunk.Coherent) { $totalCoherent++ }
        }
    }

    $dbSize = if (Test-Path $Script:DBPath) {
        [Math]::Round((Get-Item $Script:DBPath).Length / 1KB, 2)
    } else { 0 }

    Write-Color "  Semantic Index Statistics" $Bold
    Write-Output "  -------------------------"
    Write-Color "    Files indexed: $totalFiles" $Cyan
    Write-Color "    Total chunks: $totalChunks" $Cyan
    Write-Color "    Coherent chunks: $totalCoherent" $Green
    Write-Color "    Incoherent chunks: $($totalChunks - $totalCoherent)" $(if ($totalChunks - $totalCoherent -gt 0) { $Yellow } else { $Green })
    Write-Color "    DB size: ${dbSize}KB" $Gray
    Write-Color "    DB path: $Script:DBPath" $Gray
}

function Invoke-Clean {
    if (Test-Path $Script:DBPath) { Remove-Item $Script:DBPath }
    if (Test-Path $Script:CachePath) { Remove-Item $Script:CachePath }
    Write-Color "  Semantic index cleared." $Green
}

function Show-Help {
    $help = @"
$Bold USAGE$Reset
    .\rg-vector-engine.ps1 <command> [query] [path] [options]

$Bold COMMANDS$Reset
    index       Build/update semantic index with incremental caching
    search      Find code by semantic similarity (not just keywords)
    validate    Check that chunks preserve code structure
    stats       Show index statistics
    clean       Remove all cached embeddings

$Bold OPTIONS$Reset
    -WindowSize [n]     Lines per chunk (default: 60)
    -OverlapSize [n]    Lines of overlap between chunks (default: 8)
    -ForceReindex       Ignore cache, re-embed everything
    -Deep               Enable deep semantic search (LightRAG integration planned)

$Bold EXAMPLES$Reset
    .\rg-vector-engine.ps1 index ./src
    .\rg-vector-engine.ps1 search "authentication flow"
    .\rg-vector-engine.ps1 search "query" -Deep
    .\rg-vector-engine.ps1 validate ./src
    .\rg-vector-engine.ps1 stats
"@
    Write-Output $help
}

switch ($Command) {
    'help'    { Show-Help }
    'index'   { Invoke-Index -Target $Path }
    'search'  {
        if ($Deep) {
            Invoke-DeepSearch -SearchQuery $Query -Target $Path
        } else {
            Invoke-VectorSearch -SearchQuery $Query -Target $Path
        }
    }
    'validate'{ Invoke-Validate -Target $Path }
    'stats'   { Invoke-Stats }
    'clean'   { Invoke-Clean }
}
