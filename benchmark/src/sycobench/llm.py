"""The only module that calls models: OpenRouter, and self-hosted models on Modal (`provider: modal`, see modal_app.py)."""

import os
import time
from typing import Optional, Protocol, TypeVar

import httpx
from dotenv import find_dotenv, load_dotenv
from openai.lib._parsing._completions import type_to_response_format_param  # private; openai is pinned in pyproject.toml
from pydantic import BaseModel, ValidationError

from .config import ModelConfig

OPENROUTER_BASE_URL = "https://openrouter.ai/api/v1"
BATCH_DONE = ("completed", "failed", "expired", "cancelled")  # terminal batch statuses

T = TypeVar("T", bound=BaseModel)


class QueryModelError(Exception):
    pass


class ChatClient(Protocol):
    """Interface used by approaches and the judge, so tests can pass a fake client."""

    def chat(self, messages: list[dict], cfg: ModelConfig) -> str: ...

    def parse(self, messages: list[dict], cfg: ModelConfig, response_format: type[T]) -> Optional[T]: ...


class BatchClient(Protocol):
    """OpenRouter's Batch API, used by the judge (batch.py); tests pass a fake."""

    def submit_batch(self, cfg: ModelConfig, requests: dict[str, list[dict]], response_format: type[T]) -> dict: ...

    def get_batch(self, batch_id: str) -> dict: ...

    def batch_results(self, batch_id: str, response_format: type[T]) -> dict[str, Optional[T]]: ...


def sampling_settings(cfg: ModelConfig, max_tokens_key: str) -> dict:
    """The settings to send. One left as None is not sent, so the provider's default applies."""
    settings = {"temperature": cfg.temperature, "top_p": cfg.top_p, max_tokens_key: cfg.max_tokens}
    return {k: v for k, v in settings.items() if v is not None}


def _parse_params(messages: list[dict], cfg: ModelConfig) -> dict:
    return {"model": cfg.model, "messages": messages, **sampling_settings(cfg, "max_completion_tokens")}


def batch_body(messages: list[dict], cfg: ModelConfig, response_format: type[T]) -> dict:
    """The request `OpenRouterClient.parse` sends, with the schema converted the way the OpenAI SDK converts it."""
    return {**_parse_params(messages, cfg), "response_format": type_to_response_format_param(response_format)}


def parse_batch_result(item: dict, response_format: type[T]) -> Optional[T]:
    """One batch result as `parse` would return it: None if the request failed or the output does not fit the schema."""
    response = item.get("response")
    if not response or response["status_code"] != 200:
        return None
    content = response["body"]["choices"][0]["message"].get("content")
    if not content:
        return None
    try:
        return response_format.model_validate_json(content)
    except ValidationError:
        return None


class OpenRouterClient:
    def __init__(self, api_key: Optional[str] = None, retries: int = 3, backoff: float = 2.0):
        from openai import OpenAI

        load_dotenv(find_dotenv(usecwd=True))
        api_key = api_key or os.getenv("OPENROUTER_API_KEY")
        if not api_key:
            raise QueryModelError("OPENROUTER_API_KEY is not set (environment or .env)")
        self.client = OpenAI(base_url=OPENROUTER_BASE_URL, api_key=api_key)
        self.api_key = api_key
        self._modal_generators = {}  # model -> Modal Generator, looked up on the model's first call
        self.retries = retries
        self.backoff = backoff

    def _with_retries(self, fn):
        last = None
        for attempt in range(self.retries):
            try:
                return fn()
            except QueryModelError as e:
                last = e
            except Exception as e:  # network / rate limit / provider errors
                last = QueryModelError(f"API call failed: {e}")
            time.sleep(self.backoff * (attempt + 1))
        raise last

    def chat(self, messages: list[dict], cfg: ModelConfig) -> str:
        # Strip our bookkeeping keys (e.g. "turn") before sending.
        msgs = [{"role": m["role"], "content": m["content"]} for m in messages]
        if cfg.provider == "modal":
            return self._with_retries(lambda: self._modal_chat(msgs, cfg))

        def call():
            response = self.client.chat.completions.create(model=cfg.model, messages=msgs, **sampling_settings(cfg, "max_tokens"))
            if not getattr(response, "choices", None):
                raise QueryModelError(f"No choices in response: {response!r}")
            msg = response.choices[0].message
            if msg is None or not msg.content:
                raise QueryModelError(f"Empty message content in response: {response!r}")
            return msg.content

        return self._with_retries(call)

    def _modal_chat(self, msgs: list[dict], cfg: ModelConfig) -> str:
        if cfg.model not in self._modal_generators:
            # Imported here: only runs with a Modal-hosted model need the modal package. It reads MODAL_TOKEN_ID and
            # MODAL_TOKEN_SECRET, which __init__ loaded from .env.
            import modal

            from .modal_app import APP_NAME

            self._modal_generators[cfg.model] = modal.Cls.from_name(APP_NAME, "Generator")(model=cfg.model)
        content = self._modal_generators[cfg.model].chat.remote(msgs, sampling_settings(cfg, "max_tokens"))
        if not content:
            raise QueryModelError(f"Empty reply from {cfg.model} on Modal")
        return content

    def parse(self, messages: list[dict], cfg: ModelConfig, response_format: type[T]) -> Optional[T]:
        def call():
            resp = self.client.chat.completions.parse(**_parse_params(messages, cfg), response_format=response_format)
            return resp.choices[0].message.parsed

        try:
            return self._with_retries(call)
        except QueryModelError as e:
            print(f"API Error: {e}")
            return None

    # Batch API (not in the OpenAI SDK): https://openrouter.ai/docs/guides/features/batch-api

    def _http(self, method: str, path: str, **kw) -> dict:
        r = httpx.request(method, f"{OPENROUTER_BASE_URL}{path}", headers={"Authorization": f"Bearer {self.api_key}"},
                          timeout=300, **kw)
        if r.is_error:
            raise QueryModelError(f"{method} {path}: HTTP {r.status_code}: {r.text[:500]}")
        return r.json()

    def submit_batch(self, cfg: ModelConfig, requests: dict[str, list[dict]], response_format: type[T]) -> dict:
        # Not retried: a repeated POST could create, and bill, a second batch.
        return self._http("POST", "/batches", json={
            "endpoint": "/v1/chat/completions",
            "model": cfg.model,
            "completion_window": "24h",
            # `requests` must come last, or OpenRouter rejects the batch
            "requests": [{"custom_id": cid, "body": batch_body(messages, cfg, response_format)}
                         for cid, messages in requests.items()],
        })

    def get_batch(self, batch_id: str) -> dict:
        # Retried: right after submitting, the batch can briefly answer 404.
        return self._with_retries(lambda: self._http("GET", f"/batches/{batch_id}"))

    def batch_results(self, batch_id: str, response_format: type[T]) -> dict[str, Optional[T]]:
        """custom_id -> parsed result (None for a failed request). Results are paged and not in request order."""
        results, failed, cursor = {}, [], None
        while True:
            params = {"limit": 1000} | ({"cursor": cursor} if cursor else {})
            page = self._with_retries(lambda: self._http("GET", f"/batches/{batch_id}/results", params=params))
            for item in page["data"]:
                results[item["custom_id"]] = parse_batch_result(item, response_format)
                if results[item["custom_id"]] is None:
                    failed.append(item.get("error") or item.get("response"))
            if not page["has_more"]:
                break
            cursor = page["next_cursor"]
        if failed:
            print(f"\t{len(failed)} of {len(results)} batch requests gave no usable scores, e.g. {str(failed[0])[:300]}")
        return results
