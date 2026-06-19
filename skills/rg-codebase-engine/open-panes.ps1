# Windows Terminal 4-Pane Layout Script
# Save as: C:\Users\xprin\Desktop\open-panes.ps1
# Run: pwsh -File open-panes.ps1

$wt = "$env:LOCALAPPDATA\Microsoft\WindowsApps\wt.exe"

# Pane 1: rg-tool lint
& $wt -M --suppressApplicationTitle split-pane -H -- pwsh -NoProfile -File "C:\Users\xprin\Desktop\rg-tool.ps1" lint "C:\Users\xprin\Desktop\rg-tool.ps1"

Start-Sleep -Milliseconds 500

# Pane 2: rg-vector-engine stats (split vertically)
& $wt split-pane -V -- pwsh -NoProfile -File "C:\Users\xprin\Desktop\rg-vector-engine.ps1" stats

Start-Sleep -Milliseconds 500

# Pane 3: model-router route
& $wt split-pane -V -- pwsh -NoProfile -File "C:\Users\xprin\Desktop\model-router.ps1" route "security audit"

Start-Sleep -Milliseconds 500

# Pane 4: rg-vector-engine search
& $wt split-pane -V -- pwsh -NoProfile -File "C:\Users\xprin\Desktop\rg-vector-engine.ps1" search "embedding" "C:\Users\xprin\Desktop\rg-tool.ps1"

Write-Host "4 panes opened in Windows Terminal"
