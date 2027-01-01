"""Deterministic, generic REST routes for the offline Home Assistant test instance."""
from __future__ import annotations

import asyncio
import base64
from aiohttp import web
from homeassistant.components.http import HomeAssistantView

ITEMS = {"items": [{"id": "one", "title": "Example item"}, {"id": "two", "title": "Another item"}]}


class HttpDemoView(HomeAssistantView):
    url = "/api/fenton_demo/http/{route}"
    name = "api:fenton_demo:http"
    requires_auth = False

    async def get(self, request, route):
        if route == "items":
            return self.json(ITEMS)
        if route == "image":
            image = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLttAAAAABJRU5ErkJggg==")
            return web.Response(body=image, content_type="image/png", headers={"ETag": '"demo-image"'})
        if route == "status":
            return self.json({"status": int(request.query.get("code", "200"))}, status=int(request.query.get("code", "200")))
        if route == "slow":
            await asyncio.sleep(float(request.query.get("seconds", "2")))
            return self.json(ITEMS)
        if route == "redirect":
            raise web.HTTPFound("/api/fenton_demo/http/items")
        if route == "large":
            return web.Response(body=b"x" * 2 * 1024 * 1024)
        if route == "echo-auth":
            return self.json({"authorized": bool(request.headers.get("Authorization"))})
        return self.json({"error": "not_found"}, status=404)

    async def post(self, request, route):
        if route != "upload":
            return self.json({"error": "not_found"}, status=404)
        data = await request.read()
        return self.json({"bytes": len(data)})


def register(hass):
    hass.http.register_view(HttpDemoView)
