# Home Assistant Add-on: agentgateway

![Supports aarch64 Architecture][aarch64-shield]
![Supports amd64 Architecture][amd64-shield]

[agentgateway](https://agentgateway.dev) is a Rust gateway for MCP and A2A
traffic. This add-on runs it as a single endpoint that federates several MCP
servers, validates the caller's OAuth/JWT token, injects each backend's own
credential, and applies per-tool allow/deny rules.

[aarch64-shield]: https://img.shields.io/badge/aarch64-yes-green.svg

[amd64-shield]: https://img.shields.io/badge/amd64-yes-green.svg
