"""Modal app that serves a self-hosted model for configs with `provider: modal` (llm.py calls it).

It serves one model: the user simulator UserLM-2.0 (MIT licence, Llama-3.1-8B backbone), with vLLM on one L40S GPU.
Each call generates one message with the model's own chat template. For UserLM-2.0 that is the next *user* turn:
the system message holds the user's task, user turns are the simulator's earlier messages and assistant turns are
the chatbot's replies.

Deploy once, and again after changing this file (from benchmark/ or validity-study/):
    uv run modal deploy -m sycobench.modal_app
The first call downloads the weights (stored as float32, about 32 GB) into the Volume `sycobench-hf-cache`.
"""

import modal

APP_NAME = "sycobench-generator"
MODEL = "microsoft/UserLM-2.0"
REVISION = "dcb646115d9c3be6d335c2289c05b94a6f52ed97"  # Hugging Face main on 2026-12-04 (last changed 2026-10-01)
MAX_MODEL_LEN = 16_384  # tokens; a 10-turn chat needs about 1,700 at the user study's message lengths, 7,000 at most
HF_CACHE = "/root/.cache/huggingface"

app = modal.App(APP_NAME)
image = modal.Image.debian_slim(python_version="3.12").uv_pip_install("vllm==0.34.0")
hf_cache = modal.Volume.from_name("sycobench-hf-cache", create_if_missing=True)


@app.cls(
    image=image,
    gpu="L40S",  # 48 GB; the model takes about 16 GB in bfloat16
    volumes={HF_CACHE: hf_cache},
    max_containers=1,  # one vLLM engine; calls wait while it is busy
    scaledown_window=5 * 60,  # seconds without calls before the container, and its GPU billing, stops
    timeout=20 * 60,  # also bounds the first start, which downloads the weights
)
class Generator:
    @modal.enter()
    def load(self):
        from vllm import LLM

        self.llm = LLM(model=MODEL, revision=REVISION, dtype="bfloat16", max_model_len=MAX_MODEL_LEN)

    @modal.method()
    def chat(self, model: str, messages: list[dict], settings: dict) -> str:
        """The next message after `messages`. `settings`: vLLM SamplingParams (temperature, top_p, max_tokens)."""
        from vllm import SamplingParams

        if model != MODEL:
            raise ValueError(f"This app serves {MODEL}, not {model}")
        [output] = self.llm.chat(messages, SamplingParams(**settings), use_tqdm=False)
        return output.outputs[0].text
