# Digi Zero Shopping Assistant

This is a **separate Cloudflare Worker** named `digizero-shopping-assistant`. It does not call, import, or share data with the Limo Chat Worker.

- Endpoint: `https://digizero-shopping-assistant.limochat-ai.workers.dev/chat`
- Health check: `https://digizero-shopping-assistant.limochat-ai.workers.dev/health`
- Runtime: Cloudflare Workers AI, model `@cf/zai-org/glm-4.7-flash`
- Binding: `AI` (configured in `wrangler.jsonc`)
- The storefront sends a small, current product-catalog snapshot with each question. Recommendations are restricted to product slugs actually present in that catalog.
- Request size and input lengths are capped. A best-effort per-isolate rate limiter is enabled; configure Cloudflare Rate Limiting for a shared global limit before broad public traffic.

The star-shaped mark in the storefront is Gemini-inspired. The inference provider is Cloudflare Workers AI (GLM), not the Google Gemini API.

Deploy from this folder with Wrangler after authenticating the Cloudflare account:
```bash
npx wrangler deploy
```
