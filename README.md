# Tikner Tag Plugins

Plugins for [@tikner](https://tikner.ai) that connect the agent to common SaaS services.
Each service is its own plugin, so a workspace can connect exactly the services it uses.

## Plugins

## Getting Started

### Tikner Tag

```bash
# Add the marketplace first
tikner plugin marketplace add thinking-agents-lab/tikner-tag-plugins

# Install the services you use
tikner plugin install jira@tikner-tag-plugins
tikner plugin install datadog@tikner-tag-plugins
```

Once installed, skills activate automatically when relevant.

## How It Works

Each service plugin follows the same structure:

```
<service>/
├── .tikner-plugin/plugin.json   # Manifest
└── skills/<service>-api/
    ├── SKILL.md                 # How to connect and core operations
    ├── references/              # Full endpoint catalog, read on demand
    └── scripts/                 # Executable helpers (where present)
```
