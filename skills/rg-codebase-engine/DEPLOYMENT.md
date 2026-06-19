# rg-codebase-engine — Deployment Guide

Quick start guide for deploying the rg-codebase-engine skill with Mission Control.

## Prerequisites

| Requirement | Version | Install |
|-------------|---------|---------|
| ripgrep (rg) | latest | See below |
| PowerShell Core | 7+ | See below |
| Node.js | 22+ | Already required by Mission Control |
| Mission Control | 2.0+ | Must be deployed first |

### Install ripgrep

```bash
# Ubuntu/Debian
apt-get install -y ripgrep

# macOS
brew install ripgrep

# Windows
winget install BurntSushi.ripgrep.MSVC

# Verify
rg --version
```

### Install PowerShell Core

```bash
# Ubuntu/Debian
apt-get install -y powershell

# macOS
brew install --cask powershell

# Windows (built-in)
pwsh --version

# Verify
pwsh --version   # Should show 7.x+
```

## Quick Start

### 1. Verify Installation

```bash
cd skills/rg-codebase-engine

# Test rg-tool
pwsh ./rg-tool.ps1 help

# Test vector engine
pwsh ./rg-vector-engine.ps1 help

# Test model router
pwsh ./model-router.ps1 status
```

### 2. Create .rgignore

Add to Mission Control project root:

```
node_modules/
.next/
.data/
.git/
dist/
build/
*.log
```

### 3. Build Semantic Index

```bash
cd skills/rg-codebase-engine

# Index the codebase
pwsh ./rg-vector-engine.ps1 index ../../src

# Check stats
pwsh ./rg-vector-engine.ps1 stats
```

### 4. Configure Model Router

Edit `router-config.json`:

```json
{
  "models": {
    "mimo-v2.5": {
      "role": "high-velocity",
      "max_tokens": 4096,
      "temperature": 0.3
    },
    "deepseek-v4": {
      "role": "deep-reasoning",
      "max_tokens": 8192,
      "temperature": 0.1
    }
  }
}
```

## Usage

### Code Search

```bash
# Literal search (fast)
pwsh ./rg-tool.ps1 search "function authenticate" ../../src

# Find declarations
pwsh ./rg-tool.ps1 symbols "login" ../../src

# Fuzzy search
pwsh ./rg-tool.ps1 fuzzy "handler" ../../src

# Semantic search (conceptual)
pwsh ./rg-vector-engine.ps1 search "authentication flow" ../../src
```

### Linting

```bash
# Scan for anti-patterns
pwsh ./rg-tool.ps1 lint ../../src

# Dry-run replacement
pwsh ./rg-tool.ps1 replace "console.log" "" --dry-run ../../src
```

### Model Routing

```bash
# Route task to optimal model
pwsh ./model-router.ps1 route "security audit"

# View routing config
pwsh ./model-router.ps1 config
```

### Indexing

```bash
# Build semantic index
pwsh ./rg-vector-engine.ps1 index ../../src

# Validate chunk coherence
pwsh ./rg-vector-engine.ps1 validate ../../src

# Check statistics
pwsh ./rg-vector-engine.ps1 stats

# Clean index
pwsh ./rg-vector-engine.ps1 clean
```

## Integration with Mission Control

### Agent Tasks

Agents can use rg-codebase-engine tools for:

1. **Code Navigation** — `search` and `symbols` commands
2. **Quality Gates** — `lint` results trigger reviews
3. **Security Audits** — `semantic` search finds issues
4. **Cost Optimization** — Model routing minimizes token usage

### API Integration

Agents invoke tools via Mission Control's agent orchestration:

```bash
# Agent can call via CLI
pnpm mc raw --method POST --path /api/agents/<id>/task --body '{
  "type": "code-analysis",
  "tool": "rg-codebase-engine",
  "command": "search",
  "pattern": "TODO",
  "path": "./src"
}'
```

### Quality Gates

Configure quality gates to use rg-tool:

```json
{
  "quality_gates": {
    "pre_commit": {
      "lint": {
        "enabled": true,
        "tool": "rg-tool.ps1",
        "command": "lint"
      }
    }
  }
}
```

## Docker Deployment

### Add to Dockerfile

If deploying rg-codebase-engine inside Docker:

```dockerfile
# Install ripgrep and PowerShell
RUN apt-get update && apt-get install -y ripgrep powershell

# Copy skill files
COPY skills/rg-codebase-engine /app/skills/rg-codebase-engine

# Make scripts executable
RUN chmod +x /app/skills/rg-codebase-engine/*.ps1
```

### Docker Compose

Add to `docker-compose.yml`:

```yaml
services:
  mission-control:
    # ... existing config ...
    volumes:
      - rg-index:/app/skills/rg-codebase-engine/.rg_semantic_db.json

volumes:
  rg-index:
```

## Performance

### Index Size

The semantic index size depends on codebase size:

| Codebase Size | Index Size | Build Time |
|---------------|------------|------------|
| <10K lines | ~1MB | <5s |
| 10-50K lines | ~5MB | 5-15s |
| 50-100K lines | ~10MB | 15-30s |
| >100K lines | ~20MB+ | 30s+ |

### Optimization Tips

1. **Use .rgignore** — Exclude irrelevant directories
2. **Incremental indexing** — Only re-index changed files
3. **Cache embeddings** — Stored in `.rg_embedding_cache.json`
4. **Tune window size** — Adjust `WindowSize` and `OverlapSize` parameters

## Troubleshooting

### "rg not found"

```bash
# Check installation
which rg
rg --version

# Add to PATH if needed
export PATH="$PATH:/usr/local/bin"
```

### "PowerShell not found"

```bash
# Check installation
which pwsh
pwsh --version

# Install if missing (Ubuntu)
apt-get install -y powershell
```

### Index Build Fails

```bash
# Check disk space
df -h

# Clean and rebuild
pwsh ./rg-vector-engine.ps1 clean
pwsh ./rg-vector-engine.ps1 index ../../src
```

### Model Router Errors

```bash
# Check config
pwsh ./model-router.ps1 config

# Verify JSON syntax
cat router-config.json | python3 -m json.tool
```

## Files Reference

| File | Purpose |
|------|---------|
| `rg-tool.ps1` | Core CLI (8 commands: search, symbols, fuzzy, lint, replace, exec, index, help) |
| `rg-vector-engine.ps1` | Semantic engine (6 commands: index, search, validate, stats, clean, help) |
| `model-router.ps1` | LLM routing (4 commands: route, status, config, help) |
| `router-config.json` | Model routing configuration |
| `open-panes.ps1` | 4-pane launcher |
| `skill.json` | Skill metadata |
| `.rg_semantic_db.json` | Semantic index (auto-generated) |
| `.rg_embedding_cache.json` | Embedding cache (auto-generated) |
