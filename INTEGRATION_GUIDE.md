# Mission Control + MiMo-Code Integration Guide

## Overview

This guide explains how to configure Mission Control to work with MiMo-Code and other AI providers.

## Integration Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    MISSION CONTROL                               │
├─────────────────────────────────────────────────────────────────┤
│  Framework Adapters (Agent Registration)                        │
│  ├── OpenClaw, CrewAI, LangGraph, AutoGen, Claude SDK          │
│  └── NEW: MiMo-Code Adapter                                    │
│                                                                  │
│  LLM Model Providers (AI API)                                   │
│  ├── Anthropic, OpenAI, Google, Ollama, Groq, etc.             │
│  └── NEW: MiMo-Code (mimo-ultra, mimo-standard, mimo-lite)    │
│                                                                  │
│  Event Bus (EventEmitter) → SSE/WebSocket → Dashboard          │
└─────────────────────────────────────────────────────────────────┘
                             │
                             │ HTTP/WebSocket
                             ▼
┌─────────────────────────────────────────────────────────────────┐
│                      MiMo-Code Server                           │
│  - Hono HTTP server (port 4096)                                │
│  - 124 REST API endpoints                                      │
│  - Session management + Multi-provider models                  │
└─────────────────────────────────────────────────────────────────┘
```

## Configuration Steps

### Step 1: Set Environment Variables

Add to `.env`:

```bash
# MiMo-Code Configuration
MIMOCODE_URL=http://localhost:4096
MIMOCODE_API_KEY=your-mimocode-api-key

# Subscribed Providers (comma-separated)
MC_SUBSCRIBED_PROVIDERS=mimo-code,openclaw,claude-sdk

# MiMo-Code Subscription Type
MC_MIMO_CODE_SUBSCRIPTION_TYPE=professional
```

### Step 2: Start MiMo-Code Server

```bash
cd D:\MiMo-Code
pnpm dev
# or
npx mimo serve --port 4096
```

### Step 3: Start Mission Control

```bash
cd D:\mission-control
pnpm dev
# or
docker compose up
```

### Step 4: Register MiMo-Code Agent

```bash
curl -X POST http://localhost:3000/api/adapters \
  -H "Authorization: Bearer <MC_API_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "framework": "mimo-code",
    "action": "register",
    "payload": {
      "agentId": "mimo-1",
      "name": "MiMo-Code Agent",
      "metadata": {
        "version": "2.5",
        "capabilities": ["coding", "analysis", "debugging"]
      }
    }
  }'
```

### Step 5: Create Task

```bash
curl -X POST http://localhost:3000/api/tasks \
  -H "Authorization: Bearer <MC_API_KEY>" \
  -H "Content-Type: application/json" \
  -d '{
    "title": "Implement feature X",
    "assigned_to": "mimo-1",
    "priority": "high"
  }'
```

## Model Selection

MiMo-Code and DeepSeek models are available in the dashboard:

### MiMo-Code Models

| Alias | Model | Use Case |
|-------|-------|----------|
| `mimo-v2.5-pro` | mimo/MiMo-V2.5-pro | Highest quality, complex tasks |
| `mimo-v2.5` | mimo/MiMo-V2.5 | Balanced performance |

### DeepSeek Models

| Alias | Model | Use Case |
|-------|-------|----------|
| `deepseek-v4-pro` | deepseek/deepseek-v4-pro | Premium reasoning |
| `deepseek-v4-flash` | deepseek/deepseek-v4-flash | Fast inference |

## API Endpoints

### MiMo-Code
- **OpenAI Protocol:** `https://token-plan-sgp.xiaomimimo.com/v1`
- **Anthropic Protocol:** `https://token-plan-sgp.xiaomimimo.com/anthropic`

### DeepSeek
- **OpenAI Protocol:** `https://api.deepseek.com`
- **Anthropic Protocol:** `https://api.deepseek.com/anthropic`

## Wiring with Other Services

### OpenClaw Gateway
- Mission Control connects to OpenClaw for agent orchestration
- Configure `OPENCLAW_GATEWAY_HOST` in `.env`
- MiMo-Code can work alongside OpenClaw agents

### Claude Code
- Mission Control has built-in Claude Code integration
- Session tracking from `~/.claude/projects/`
- MiMo-Code can replace or supplement Claude Code

### MCP Servers
- MiMo-Code supports MCP server integration
- Configure via `mcp.add` endpoint or `mimocode.json`
- Mission Control can monitor MCP tool usage

## Verification

1. Check adapter list:
   ```bash
   curl http://localhost:3000/api/adapters
   # Should include "mimo-code" in the list
   ```

2. Check model catalog:
   ```bash
   curl http://localhost:3000/api/models
   # Should include mimo-ultra, mimo-standard, mimo-lite
   ```

3. Check agent registration:
   ```bash
   curl http://localhost:3000/api/agents
   # Should show registered MiMo-Code agents
   ```

## Troubleshooting

| Issue | Solution |
|-------|----------|
| Adapter not found | Check `mimo-code` is in adapters/index.ts |
| Connection refused | Ensure MiMo-Code server is running on port 4096 |
| API key invalid | Verify `MIMOCODE_API_KEY` in .env |
| Models not showing | Check MODEL_CATALOG in src/lib/models.ts |
