"""Foundry hosted agent: a Microsoft Agent Framework agent whose model calls go through the AI Gateway.

Foundry runs this container and sends it Responses-protocol requests on port 8088. Each request runs the agent, which
calls the gateway alias (for example chat-prod) with the hosted agent's own Microsoft Entra identity. The gateway
applies the landing zone's limits, content safety and failover, and its telemetry feeds the monitoring dashboard.

Environment variables (set by scripts/agents/Deploy-HostedAgent.ps1):
  GATEWAY_MODELS_ENDPOINT  https://<gateway>/default/models/openai/v1
  MODEL_ALIAS              gateway alias, for example chat-prod
  AGENT_INSTRUCTIONS       optional system instructions
"""
import asyncio
import os

from agent_framework import Agent, Message
from agent_framework.openai import OpenAIChatCompletionClient
from azure.ai.agentserver.responses import CreateResponse, ResponseContext, ResponsesAgentServerHost, TextResponse
from azure.identity.aio import DefaultAzureCredential

GATEWAY_SCOPE = "https://ai.gateway.azure.com/.default"
ENDPOINT = os.environ["GATEWAY_MODELS_ENDPOINT"]
ALIAS = os.environ.get("MODEL_ALIAS", "chat")
INSTRUCTIONS = os.environ.get(
    "AGENT_INSTRUCTIONS",
    "You are the AI Landing Zone hosted agent. Answer briefly and precisely. "
    "Every model call you make goes through the organization's AI Gateway.",
)

credential = DefaultAzureCredential()
app = ResponsesAgentServerHost()


async def history_messages(context: ResponseContext) -> list[Message]:
    # Earlier turns of this conversation (the caller sends previous_response_id), as real chat messages. Last 10.
    messages = []
    for item in await context.get_history():
        d = item.as_dict() if hasattr(item, "as_dict") else dict(item)
        if d.get("type") != "message" or d.get("role") not in ("user", "assistant"):
            continue
        text = " ".join(c.get("text", "") for c in d.get("content") or [] if c.get("text"))
        if text and not text.startswith("[gateway call failed]"):
            messages.append(Message(d["role"], [text]))
    return messages[-10:]


async def run_agent(messages: list[Message]) -> str:
    # A fresh token per request: tokens expire after about an hour and hosted sessions can live longer.
    token = await credential.get_token(GATEWAY_SCOPE)
    agent = Agent(
        client=OpenAIChatCompletionClient(model=ALIAS, base_url=ENDPOINT, api_key=token.token),
        name="ailz-hosted-agent",
        instructions=INSTRUCTIONS,
    )
    result = await agent.run(messages)
    return result.text


@app.response_handler
async def handler(request: CreateResponse, context: ResponseContext, cancellation_signal: asyncio.Event):
    question = await context.get_input_text()
    try:
        answer = await run_agent(await history_messages(context) + [Message("user", [question])])
    except Exception as e:  # report the gateway's answer (401/403/429/400) instead of a bare 500
        answer = f"[gateway call failed] {type(e).__name__}: {e}"
    return TextResponse(context, request, text=answer)


if __name__ == "__main__":
    app.run()
