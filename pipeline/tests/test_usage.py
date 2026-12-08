from types import SimpleNamespace

from earshot import llm, usage


def test_transcription_cost_per_minute(tmp_path):
    usage.transcription(tmp_path, "gpt-4o-transcribe-diarize", 600)
    usage.transcription(tmp_path, "gpt-4o-transcribe-diarize", 30)
    entries = usage.load(tmp_path)
    assert [e["usd"] for e in entries] == [0.06, 0.003]
    assert entries[0]["kind"] == "transcribe" and entries[0]["seconds"] == 600 and "at" in entries[0]


def test_openai_tokens_priced_unknown_models_left_empty(tmp_path):
    usage.llm(tmp_path, "openai", "gpt-4.1", 1_000_000, 100_000)
    usage.llm(tmp_path, "anthropic", "claude-opus-5-5", 1000, 200)
    a, b = usage.load(tmp_path)
    assert a["usd"] == 2.8 and b["usd"] is None and b["input_tokens"] == 1000


def test_openai_llm_call_records_its_tokens(tmp_path, monkeypatch):
    class Client:
        def __init__(self, **kw):
            self.chat = SimpleNamespace(completions=SimpleNamespace(create=lambda **kw: SimpleNamespace(
                choices=[SimpleNamespace(message=SimpleNamespace(content="ok"))],
                usage=SimpleNamespace(prompt_tokens=500, completion_tokens=50))))

    import openai
    monkeypatch.setattr(openai, "OpenAI", Client)
    monkeypatch.setattr(llm.secrets, "openai_key", lambda: "sk-test")
    assert llm._openai("hi", tmp_path, None, "smart") == "ok"
    (e,) = usage.load(tmp_path)
    assert (e["provider"], e["input_tokens"], e["output_tokens"]) == ("openai", 500, 50)


def test_a_broken_usage_file_never_fails_the_step(tmp_path):
    (tmp_path / "usage.json").write_text("{not json")
    usage.transcription(tmp_path, "m", 60)        # must not raise


def test_a_usage_file_that_is_not_a_list_is_replaced_not_fatal(tmp_path):
    (tmp_path / "usage.json").write_text('{"oops": 1}')
    usage.transcription(tmp_path, "m", 60)
    assert [e["kind"] for e in usage.load(tmp_path)] == ["transcribe"]
