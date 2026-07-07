import json
import os
from typing import Any, TypeVar

from pydantic import BaseModel


DEFAULT_MODEL = "gpt-5.5"
ResponseModel = TypeVar("ResponseModel", bound=BaseModel)


def _usage_field(usage: Any, field_name: str) -> int | None:
    if usage is None:
        return None
    if isinstance(usage, dict):
        value = usage.get(field_name)
    else:
        value = getattr(usage, field_name, None)

    if value is None:
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def _log_usage(usage: Any) -> None:
    input_tokens = _usage_field(usage, "input_tokens")
    output_tokens = _usage_field(usage, "output_tokens")
    total_tokens = _usage_field(usage, "total_tokens")
    if input_tokens is None or output_tokens is None or total_tokens is None:
        print("OpenAI usage unavailable", flush=True)
        return

    print(
        "OpenAI usage: "
        f"input_tokens={input_tokens} "
        f"output_tokens={output_tokens} "
        f"total_tokens={total_tokens}",
        flush=True,
    )


def generate_structured_response(
    *,
    instructions: str,
    user_payload: dict[str, Any],
    response_model: type[ResponseModel],
) -> ResponseModel | None:
    # OpenAI SDKへの依存はこのファイルに閉じ込めます。
    # NPC会話やクエスト生成が増えても、呼び出し口はこの関数を再利用できます。
    from openai import OpenAI

    client = OpenAI(api_key=os.getenv("OPENAI_API_KEY"))
    model = os.getenv("OPENAI_MODEL", DEFAULT_MODEL)
    response = client.responses.parse(
        model=model,
        instructions=instructions,
        input=json.dumps(user_payload, ensure_ascii=False),
        text_format=response_model,
    )
    _log_usage(getattr(response, "usage", None))
    return response.output_parsed
