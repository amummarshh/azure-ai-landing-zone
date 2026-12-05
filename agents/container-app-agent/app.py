"""Container App agent: a web chat on Azure Container Apps, with two backends.

  BACKEND=gateway       (default) a Microsoft Agent Framework agent in this app calls the AI Gateway alias
                        (for example chat-prod) with the spoke's workload managed identity.
  BACKEND=hosted-agent  the chat talks to a Foundry hosted agent (scripts/agents/Deploy-HostedAgent.ps1) through the
                        project's Responses endpoint; the hosted agent calls the AI Gateway itself.

Either way the model call is governed (limits, content safety, failover) and appears on the dashboard. The Container
Apps environment is internal, and so is the Foundry project: open the chat from the jumpbox.

Environment variables (set by scripts/agents/Deploy-ContainerAppAgent.ps1):
  BACKEND                  gateway | hosted-agent
  GATEWAY_MODELS_ENDPOINT  https://<gateway>/default/models/openai/v1 (gateway backend)
  MODEL_ALIAS              gateway alias, for example chat-prod (gateway backend)
  PROJECT_ENDPOINT         https://<account>.services.ai.azure.com/api/projects/<project> (hosted-agent backend)
  HOSTED_AGENT_NAME        hosted agent name, for example ailz-hosted-agent (hosted-agent backend)
  AZURE_CLIENT_ID          client ID of the user-assigned workload identity
  AGENT_INSTRUCTIONS       optional system instructions (gateway backend)
"""
import os
import time
import uuid
from pathlib import Path

import httpx
from agent_framework import Agent, Message
from agent_framework.openai import OpenAIChatCompletionClient
from azure.identity.aio import DefaultAzureCredential
from fastapi import FastAPI
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel

GATEWAY_SCOPE = "https://ai.gateway.azure.com/.default"
FOUNDRY_SCOPE = "https://ai.azure.com/.default"
BACKEND = os.environ.get("BACKEND", "gateway")
ENDPOINT = os.environ.get("GATEWAY_MODELS_ENDPOINT", "")
ALIAS = os.environ.get("MODEL_ALIAS", "chat")
PROJECT_ENDPOINT = os.environ.get("PROJECT_ENDPOINT", "").rstrip("/")
HOSTED_AGENT = os.environ.get("HOSTED_AGENT_NAME", "ailz-hosted-agent")
LABEL = f"hosted agent {HOSTED_AGENT}" if BACKEND == "hosted-agent" else ALIAS
INSTRUCTIONS = os.environ.get(
    "AGENT_INSTRUCTIONS",
    "You are the AI Landing Zone web chat agent, built with Microsoft Agent Framework and hosted on Azure Container "
    "Apps. Answer briefly. Every model call you make goes through the organization's AI Gateway.",
)

# AZURE_CLIENT_ID selects the user-assigned identity; locally it falls back to your az login.
credential = DefaultAzureCredential()
app = FastAPI(title="AI Landing Zone agent")
sessions: dict[str, list[dict]] = {}  # gateway backend: session id -> chat history (in memory; one replica)
last_response: dict[str, str] = {}  # hosted-agent backend: session id -> last response id (the agent keeps history)


class ChatRequest(BaseModel):
    message: str
    session_id: str | None = None


@app.get("/")
async def index():
    return FileResponse(Path(__file__).parent / "static" / "index.html")


@app.get("/healthz")
async def healthz():
    target = f"{PROJECT_ENDPOINT}/agents/{HOSTED_AGENT}" if BACKEND == "hosted-agent" else ENDPOINT
    return {"status": "ok", "backend": BACKEND, "label": LABEL, "alias": LABEL, "gateway": target}


async def ask_gateway(session_id: str, message: str) -> str:
    history = sessions.setdefault(session_id, [])
    # Earlier turns go to the model as real chat messages (last 10). Pasting them into the new message as text
    # ("user: ... assistant: ...") looks like a prompt injection to the content filter, which then blocks it.
    prompt = [Message(t["role"], [t["text"]]) for t in history[-10:]] + [Message("user", [message])]
    token = await credential.get_token(GATEWAY_SCOPE)
    agent = Agent(
        client=OpenAIChatCompletionClient(model=ALIAS, base_url=ENDPOINT, api_key=token.token),
        name="ailz-container-app-agent",
        instructions=INSTRUCTIONS,
    )
    answer = (await agent.run(prompt)).text
    history += [{"role": "user", "text": message}, {"role": "assistant", "text": answer}]
    return answer


async def ask_hosted_agent(session_id: str, message: str) -> str:
    token = await credential.get_token(FOUNDRY_SCOPE)
    body = {"input": message, "store": True}
    if session_id in last_response:  # the hosted agent rebuilds the conversation from this
        body["previous_response_id"] = last_response[session_id]
    url = f"{PROJECT_ENDPOINT}/agents/{HOSTED_AGENT}/endpoint/protocols/openai/responses?api-version=v1"
    async with httpx.AsyncClient(timeout=300) as client:
        r = await client.post(url, json=body, headers={"Authorization": f"Bearer {token.token}"})
    if r.status_code != 200:
        raise RuntimeError(f"Error code: {r.status_code} - {r.text[:500]}")
    data = r.json()
    text = " ".join(c.get("text", "") for o in data.get("output", []) if o.get("type") == "message"
                    for c in o.get("content", []) if c.get("type") == "output_text")
    if text.startswith("[gateway call failed]"):  # the agent's own model call was refused (for example 400, 429)
        raise RuntimeError(text)
    last_response[session_id] = data["id"]
    return text


@app.post("/api/chat")
async def chat(body: ChatRequest):
    session_id = body.session_id or str(uuid.uuid4())
    started = time.perf_counter()
    try:
        ask = ask_hosted_agent if BACKEND == "hosted-agent" else ask_gateway
        answer, status = await ask(session_id, body.message), "ok"
    except Exception as e:  # show the refusal (401, 403, 429, content filter) in the chat; it stays out of the history
        answer, status = f"{type(e).__name__}: {e}", "error"
    elapsed_ms = int((time.perf_counter() - started) * 1000)
    return JSONResponse({"session_id": session_id, "answer": answer, "status": status, "alias": LABEL, "elapsed_ms": elapsed_ms})
