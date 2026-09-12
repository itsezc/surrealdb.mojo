# `spectron`: a typed Mojo client for the Spectron knowledge and memory API.
#
# The public surface is the verb-tree façade most callers want:
#
# ```mojo
# from spectron import Spectron
# from std.collections import Optional
#
# def main():
#     var memory = Spectron("acme-prod", api_key=Optional(String("sk-...")))
#     _ = memory.remember("I work at Acme as CTO")
#     var hits = memory.recall("what do I do at Acme")
#     print(hits.tier, len(hits.hits))
# ```
#
# `SpectronManagement` is the control-plane client (contexts and keys). The
# request/response shapes track `doc/spec/enduser.swagger.json` and
# `management.swagger.json` from the Spectron repository.

from .client import Spectron, Message
from .management import SpectronManagement
from .connection import Connection, DEFAULT_BASE_URL, resolve_token
from .namespaces import (
    DocumentKeywords,
    Documents,
    Entities,
    Keys,
    Lifecycle,
    Principals,
    Scopes,
    Sessions,
    Traces,
)
from .models import (
    AuditResult,
    ChatResult,
    ConsolidateResult,
    ContextQueryResult,
    ElaborateResult,
    FactsBatchResult,
    FactsResult,
    ForgetResult,
    MemoryHit,
    ProfileResult,
    QueryResult,
    ReflectResult,
    StateResult,
    UploadResult,
    WhoamiResult,
)
from .streaming import ChatChunk, parse_sse, assemble_reply
from .errors import SpectronApiError, SpectronErrorKind, kind_for_status
from .json import (
    JsonValue,
    parse_json,
    JsonBuilder,
    json_escape,
    str_array_json,
)
from .retry import RetryPolicy, idempotency_key, sha256_hex
from .scope import scope_paths, scope_path, scope_pairs
from .util import QueryString, quote_component, body_or_none

comptime SPECTRON_SDK_VERSION = "0.1.0"
