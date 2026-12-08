import pytest

from earshot import secrets


@pytest.fixture
def home(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.delenv("OPENAI_API_KEY", raising=False)
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
    (tmp_path / ".config/secrets").mkdir(parents=True)
    return tmp_path


def test_redact_tokens():
    s = "url https://api.telegram.org/bot123456:AA-bb_CC/sendDocument key=sk-proj-ab_12 ok"
    assert secrets.redact(s) == "url https://api.telegram.org/bot<REDACTED>/sendDocument key=sk-<REDACTED> ok"


def test_openai_key_from_file(home):
    (home / ".config/secrets/openai.env").write_text('# comment\nexport OPENAI_API_KEY="sk-file"\n')
    assert secrets.openai_key() == "sk-file"


def test_key_env_wins_over_file(home, monkeypatch):
    (home / ".config/secrets/openai.env").write_text("OPENAI_API_KEY=sk-file\n")
    monkeypatch.setenv("OPENAI_API_KEY", "sk-env")
    assert secrets.openai_key() == "sk-env"


def test_missing_key_raises_without_value(home):
    with pytest.raises(secrets.SecretMissing):
        secrets.openai_key()
    assert secrets.anthropic_key_or_none() is None


def test_telegram_none_without_files(home):
    assert secrets.telegram() is None


def test_telegram_reads_both_files(home):
    (home / ".config/secrets/claude-mate-bot.env").write_text("TG_CLAUDE_BOT_TOKEN=123:abc\n")
    bot = home / "Projects/Floatrx/claude-bot"
    bot.mkdir(parents=True)
    (bot / ".env").write_text("OTHER=1\nOWNER_CHAT_ID=42\n")
    assert secrets.telegram() == ("123:abc", "42")
