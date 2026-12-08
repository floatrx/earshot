"""Shared error types. `retryable` decides the CLI exit code (75 vs 1)."""


class StepError(RuntimeError):
    def __init__(self, message: str, retryable: bool):
        super().__init__(message)
        self.retryable = retryable


class LLMError(StepError):
    def __init__(self, message: str, retryable: bool, schema_violation: bool = False):
        super().__init__(message, retryable)
        self.schema_violation = schema_violation
