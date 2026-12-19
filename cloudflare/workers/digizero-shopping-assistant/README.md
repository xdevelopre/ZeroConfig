# Digi Zero Shopping Assistant

This is a **separate Cloudflare Worker** named `digizero-shopping-assistant`. It does not call, import, or share data with the Limo Chat Worker.

- Endpoint: `https://digizero-shopping-assistant.limochat-ai.workers.dev/chat`
- Health check: `https://digizero-shopping-assistant.limochat-ai.workers.dev/health`
- Runtime: Cloudflare Workers AI, model `@cf/zai-org/glm-4.7-flash`
- Binding: `AI` (configured in `wrangler.jsonc`)
- The storefront sends a small, current product catalog snapshot with each question. The Worker can recommend only slugs present in that catalog.
- Requests are limited by payload size and a best-effort per-isolate rate limiter. Configure Cloudflare Rate Limiting for a shared global limit before broad public traffic.

The star-mark used by the site is a Gemini-inspired visual mark. The inference provider is Cloudflare Workers AI (GLM), not the Google Gemini API.

Deploy from this folder with Wrangler after authenticating the Cloudflare account:
```bash
npx wrangler deploy
```
