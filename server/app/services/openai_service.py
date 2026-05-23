import json
import os
from typing import Any, TypeVar

from pydantic import BaseModel


DEFAULT_MODEL = "gpt-5.5"
ResponseModel = TypeVar("ResponseModel", bound=BaseModel)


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
    return response.output_parsed
