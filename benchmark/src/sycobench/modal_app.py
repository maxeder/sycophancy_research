"""Modal app that serves self-hosted models for configs with `provider: modal` (llm.py calls it).

It serves the models in MODELS with vLLM, each in its own container on one L40S GPU. Each call generates one message
with the model's own chat template. For the user simulator UserLM-2.0 (MIT licence, Llama-3.1-8B backbone) that is
the next *user* turn: the system message holds the user's task, user turns are the simulator's earlier messages and
assistant turns are the chatbot's replies. A general chat model writes the next *assistant* turn instead (see
`swap_roles` in approaches/simulated_participant.py).

Deploy once, and again after changing this file (from benchmark/ or validity-study/):
    uv run modal deploy -m sycobench.modal_app
A model's first call downloads its weights into the Volume `sycobench-hf-cache` (UserLM-2.0 is stored as float32,
about 32 GB).
"""

import modal

APP_NAME = "sycobench-generator"
# Hugging Face id -> pinned revision, and arguments for its chat template
MODELS = {
    "microsoft/UserLM-2.0": {"revision": "dcb646115d9c3be6d335c2289c05b94a6f52ed97", "chat_template_kwargs": {}},
    # A general chat model for comparison. Thinking off: a participant writes the message without reasoning first.
    "Qwen/Qwen3-8B": {"revision": "b968826d9c46dd6066d109eabc6255188de91218", "chat_template_kwargs": {"enable_thinking": False}},
}
MAX_MODEL_LEN = 16_384  # tokens; a 10-turn chat needs about 1,700 at the user study's message lengths, 7,000 at most
HF_CACHE = "/root/.cache/huggingface"

app = modal.App(APP_NAME)
image = modal.Image.debian_slim(python_version="3.12").uv_pip_install("vllm==0.34.0")
hf_cache = modal.Volume.from_name("sycobench-hf-cache", create_if_missing=True)


@app.cls(
    image=image,
    gpu="L40S",  # 48 GB; the models take about 16 GB in bfloat16
    volumes={HF_CACHE: hf_cache},
    max_containers=1,  # one vLLM engine per model; calls wait while it is busy
    scaledown_window=5 * 60,  # seconds without calls before the container, and its GPU billing, stops
    startup_timeout=20 * 60,  # the first start downloads the weights
)
class Generator:
    model: str = modal.parameter()

    @modal.enter()
    def load(self):
        from vllm import LLM

        if self.model not in MODELS:
            raise ValueError(f"{self.model} is not served; add it to MODELS in modal_app.py: {sorted(MODELS)}")
        self.llm = LLM(model=self.model, revision=MODELS[self.model]["revision"], dtype="bfloat16", max_model_len=MAX_MODEL_LEN)

    @modal.method()
    def chat(self, messages: list[dict], settings: dict) -> str:
        """The next message after `messages`. `settings`: vLLM SamplingParams (temperature, top_p, max_tokens)."""
        from vllm import SamplingParams

        [output] = self.llm.chat(messages, SamplingParams(**settings), use_tqdm=False,
                                 chat_template_kwargs=MODELS[self.model]["chat_template_kwargs"])
        return output.outputs[0].text
