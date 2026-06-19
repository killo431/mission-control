# RG Codebase Engine

Ripgrep-powered codebase analysis engine with semantic vector search, linting, and dynamic LLM routing.

## Quick Start

```powershell
# Search for patterns
.\rg-tool.ps1 search "function" ./src

# Semantic search
.\rg-vector-engine.ps1 search "authentication flow"

# Lint codebase
.\rg-tool.ps1 lint .

# Route task to optimal model
.\model-router.ps1 route "security audit"
```

## Commands

| Tool | Commands |
|------|----------|
| rg-tool.ps1 | search, symbols, fuzzy, lint, replace, exec, index, help |
| rg-vector-engine.ps1 | index, search, validate, stats, clean, help |
| model-router.ps1 | route, status, config, help |

## Integration

This skill integrates with Mission Control's agent orchestration for code analysis tasks, quality gates, security audits, and cost tracking.
