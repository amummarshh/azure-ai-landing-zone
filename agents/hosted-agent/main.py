"""Foundry hosted agent: a Microsoft Agent Framework agent whose model and tool calls go through the AI Gateway.

Foundry runs this container and sends it Responses-protocol requests on port 8088. Each request runs the agent, which
calls the gateway alias (for example chat-prod) with the hosted agent's own Microsoft Entra identity. The gateway
applies the landing zone's limits, content safety and failover, and its telemetry feeds the monitoring dashboard.

With MCP_LEARN_URL set, the agent also has the Microsoft Learn MCP server that the gateway publishes (search and read
official Microsoft documentation), so it can answer about current products instead of only from what the model learned
in training. Tool calls go through the gateway too (rate limit, blocked tools, telemetry) with the same identity.

Environment variables (set by scripts/agents/Deploy-HostedAgent.ps1):
  GATEWAY_MODELS_ENDPOINT  https://<gateway>/default/models/openai/v1
  MODEL_ALIAS              gateway alias, for example chat-prod
  MCP_LEARN_URL            optional: https://<gateway>/default/toolservers/learn/mcp
  AGENT_INSTRUCTIONS       optional system instructions
"""
import asyncio
import contextlib
import os

from agent_framework import Agent, MCPStreamableHTTPTool, Message
from agent_framework.openai import OpenAIChatCompletionClient
from azure.ai.agentserver.responses import CreateResponse, ResponseContext, ResponsesAgentServerHost, TextResponse
from azure.identity.aio import DefaultAzureCredential

GATEWAY_SCOPE = "https://ai.gateway.azure.com/.default"
ENDPOINT = os.environ["GATEWAY_MODELS_ENDPOINT"]
ALIAS = os.environ.get("MODEL_ALIAS", "chat")
MCP_LEARN_URL = os.environ.get("MCP_LEARN_URL", "")
INSTRUCTIONS = os.environ.get(
    "AGENT_INSTRUCTIONS",
    "You are the AI Landing Zone hosted agent. Answer briefly and precisely. "
    "Every model call you make goes through the organization's AI Gateway. "
    + ("For any question about Microsoft products, services, Azure or Microsoft Foundry, search the official "
       "documentation with the Microsoft Learn tools right away (never ask for permission), base your answer on what "
       "you find, and end with the URL of the page you used. Product names change; trust the documentation over what "
       "you remember."
       if MCP_LEARN_URL else ""),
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


def with_explicit_content(message, prepared: list[dict]) -> list[dict]:
    # An assistant turn that only calls tools is sent without a "content" field. Chat aliases accept that, but the
    # gateway's automatic model selection (model router, preview) rejects it: 400 ModelRouterInputUnsupported, "The
    # request payload is not supported by automatic model selection". "content": null is valid for every alias.
    for m in prepared:
        if m.get("role") == "assistant" and "content" not in m:
            m["content"] = None
    return prepared

def served_model(result) -> str | None:
    # The model that answered (last model response). With chat-auto, model router picks it per prompt.
    raw = getattr(result, "raw_representation", None)
    if isinstance(raw, list):
        raw = raw[-1] if raw else None
    return getattr(raw, "model", None) or getattr(raw, "model_id", None)


async def run_agent(messages: list[Message]) -> tuple[str, str | None]:
    # A fresh token per request: tokens expire after about an hour and hosted sessions can live longer. The same token
    # (audience: the AI Gateway) authorizes the model alias and the MCP tool server.
    token = await credential.get_token(GATEWAY_SCOPE)
    client = OpenAIChatCompletionClient(model=ALIAS, base_url=ENDPOINT, api_key=token.token, message_preparer=with_explicit_content)
    note = ""
    async with contextlib.AsyncExitStack() as stack:
        tools = []
        if MCP_LEARN_URL:
            for attempt in (1, 2):  # one retry, with a fresh client: the first MCP handshake is sometimes slow
                learn = MCPStreamableHTTPTool(
                    name="microsoft_learn",
                    url=MCP_LEARN_URL,
                    description="Search and read official Microsoft documentation on Microsoft Learn.",
                    static_headers={"Authorization": f"Bearer {token.token}"},
                    approval_mode="never_require",
                )
                try:
                    tools.append(await stack.enter_async_context(learn))
                    note = ""
                    break
                except Exception as e:  # tool server unreachable or refused (for example no Tools User role yet)
                    note = f" [Microsoft Learn search unavailable: {type(e).__name__}: {str(e)[:200]}]"
        agent = Agent(client=client, name="ailz-hosted-agent", instructions=INSTRUCTIONS, tools=tools or None)
        # Model refusals (content filter 400, 429) propagate to the handler as before.
        result = await agent.run(messages)
        return result.text + note, served_model(result)


@app.response_handler
async def handler(request: CreateResponse, context: ResponseContext, cancellation_signal: asyncio.Event):
    question = await context.get_input_text()
    model = None
    try:
        answer, model = await run_agent(await history_messages(context) + [Message("user", [question])])
    except Exception as e:  # report the gateway's answer (401/403/429/400) instead of a bare 500
        answer = f"[gateway call failed] {type(e).__name__}: {e}"

    def add_model(response):
        # Which model answered, for the web chat and the test script: response metadata "served_model".
        if model:
            response.metadata = {"served_model": model}

    return TextResponse(context, request, text=answer, configure=add_model)


if __name__ == "__main__":
    app.run()
