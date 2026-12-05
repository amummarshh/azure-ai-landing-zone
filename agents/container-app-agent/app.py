"""Container App agent: a Microsoft Agent Framework agent with a web chat, hosted on Azure Container Apps.

The browser talks to this app; the agent calls the AI Gateway alias (for example chat-prod) with the spoke's workload
managed identity, so the model call is governed (limits, content safety, failover) and appears on the dashboard.
The Container Apps environment is internal: open the chat from the jumpbox.

Environment variables (set by scripts/agents/Deploy-ContainerAppAgent.ps1):
  GATEWAY_MODELS_ENDPOINT  https://<gateway>/default/models/openai/v1
  MODEL_ALIAS              gateway alias, for example chat-prod
  AZURE_CLIENT_ID          client ID of the user-assigned workload identity
  AGENT_INSTRUCTIONS       optional system instructions
"""
import os
import time
import uuid
from pathlib import Path

from agent_framework import Agent, Message
from agent_framework.openai import OpenAIChatCompletionClient
from azure.identity.aio import DefaultAzureCredential
from fastapi import FastAPI
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel

GATEWAY_SCOPE = "https://ai.gateway.azure.com/.default"
ENDPOINT = os.environ["GATEWAY_MODELS_ENDPOINT"]
ALIAS = os.environ.get("MODEL_ALIAS", "chat")
INSTRUCTIONS = os.environ.get(
    "AGENT_INSTRUCTIONS",
    "You are the AI Landing Zone web chat agent, built with Microsoft Agent Framework and hosted on Azure Container "
    "Apps. Answer briefly. Every model call you make goes through the organization's AI Gateway.",
)

# AZURE_CLIENT_ID selects the user-assigned identity; locally it falls back to your az login.
credential = DefaultAzureCredential()
app = FastAPI(title="AI Landing Zone agent")
sessions: dict[str, list[dict]] = {}  # session id -> chat history (in memory; one replica)


class ChatRequest(BaseModel):
    message: str
    session_id: str | None = None


@app.get("/")
async def index():
    return FileResponse(Path(__file__).parent / "static" / "index.html")


@app.get("/healthz")
async def healthz():
    return {"status": "ok", "alias": ALIAS, "gateway": ENDPOINT}


@app.post("/api/chat")
async def chat(body: ChatRequest):
    session_id = body.session_id or str(uuid.uuid4())
    history = sessions.setdefault(session_id, [])
    # Earlier turns go to the model as real chat messages (last 10). Pasting them into the new message as text
    # ("user: ... assistant: ...") looks like a prompt injection to the content filter, which then blocks it.
    prompt = [Message(t["role"], [t["text"]]) for t in history[-10:]] + [Message("user", [body.message])]
    started = time.perf_counter()
    try:
        token = await credential.get_token(GATEWAY_SCOPE)
        agent = Agent(
            client=OpenAIChatCompletionClient(model=ALIAS, base_url=ENDPOINT, api_key=token.token),
            name="ailz-container-app-agent",
            instructions=INSTRUCTIONS,
        )
        result = await agent.run(prompt)
        answer, status = result.text, "ok"
    except Exception as e:  # show the gateway's answer (401, 403, 429, content filter) in the chat
        answer, status = f"{type(e).__name__}: {e}", "error"
    elapsed_ms = int((time.perf_counter() - started) * 1000)
    history.append({"role": "user", "text": body.message})
    if status == "ok":  # keep refused or failed turns out of the history the model sees next time
        history.append({"role": "assistant", "text": answer})
    else:
        history.pop()
    return JSONResponse({"session_id": session_id, "answer": answer, "status": status, "alias": ALIAS, "elapsed_ms": elapsed_ms})
