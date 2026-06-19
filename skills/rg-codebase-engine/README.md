# RG Codebase Engine

Ripgrep-powered codebase analysis engine with semantic vector search, linting, and dynamic LLM routing.

## Features

- **Code Search** — Fast literal pattern matching with ripgrep
- **Semantic Search** — Vector embeddings for conceptual code matching
- **Linting** — Anti-pattern detection, security scanning, complexity analysis
- **Model Routing** — Dynamic MiMo-V2.5/DeepSeek-V4 task routing
- **Incremental Indexing** — File hash-based cache updates

## Usage

### Search Commands

```bash
# Literal search (fast)
rg-tool.ps1 search "function" ./src

# Semantic search (conceptual)
rg-vector-engine.ps1 search "authentication flow"

# Find declarations
rg-tool.ps1 symbols "login"
```

### Linting

```bash
# Scan for anti-patterns
rg-tool.ps1 lint .

# Preview changes
rg-tool.ps1 replace "console.log" "" --dry-run
```

### Indexing

```bash
# Build semantic index
rg-vector-engine.ps1 index ./src

# Check statistics
rg-vector-engine.ps1 stats

# Validate chunk coherence
rg-vector-engine.ps1 validate ./src
```

### Model Routing

```bash
# Route task to optimal model
model-router.ps1 route "security audit"

# Check router status
model-router.ps1 status
```

## Integration with Mission Control

This skill integrates with Mission Control's agent orchestration:

1. **Agent Tasks** — Agents can use rg-tool for code analysis tasks
2. **Quality Gates** — Lint results can trigger quality reviews
3. **Security Audits** — Semantic search helps find security issues
4. **Cost Tracking** — Model routing optimizes token usage

## Configuration

### .rgignore

Create a `.rgignore` file to exclude directories:

```
node_modules/
.venv/
dist/
build/
.git/
```

### router-config.json

Configure model routing behavior:

```json
{
  "models": {
    "mimo-v2.5": { "role": "high-velocity" },
    "deepseek-v4": { "role": "deep-reasoning" }
  }
}
```

## Requirements

- PowerShell Core 7+
- ripgrep (rg) installed and in PATH
- Node.js 22+ (for web UI)

## Files

| File | Purpose |
|------|---------|
| `rg-tool.ps1` | Core CLI (8 commands) |
| `rg-vector-engine.ps1` | Semantic engine (6 commands) |
| `model-router.ps1` | LLM routing (4 commands) |
| `router-config.json` | Routing configuration |
| `open-panes.ps1` | 4-pane launcher |
