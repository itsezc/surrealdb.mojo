"""Experimental SurrealDB SDK for Mojo: HTTP and WebSocket, CBOR and JSON,
against SurrealDB 3.x and 4.0. The API may change without notice."""


from .client import (
    AsyncSessionHandle,
    AsyncSurrealClient,
    AsyncTransactionHandle,
    SessionHandle,
    SurrealClient,
    TransactionHandle,
)
from .cbor import (
    CborCodec,
    CborTags,
    CborValueDecoder,
    CborValueEncoder,
    DecodedValue,
    decode_value,
    encode_none,
    encode_value,
)
from .json import JsonCodec, decode_json_value, encode_json_value
from .errors import (
    SurrealError,
    SurrealErrorInfo,
    SurrealErrorKind,
    fail,
    fail_auth,
    fail_connection,
    fail_decode,
    fail_engine,
    fail_live,
    fail_protocol,
    fail_query,
    fail_rpc,
    fail_serialization,
    fail_unsupported_feature,
)
from .events import EventLog, SurrealEvent, SurrealEventKind
from .types import (
    ClientOptions,
    ConnectOptions,
    HeaderMap,
    QueryResultChunk,
    ReconnectPolicy,
    RpcErrorObject,
    RpcFormat,
    RpcRequest,
    RpcResponse,
)
from .query_builder import (
    CreateBuilder,
    DeleteBuilder,
    InsertBuilder,
    QueryBuilder,
    SelectBuilder,
    UpdateBuilder,
    UpsertBuilder,
)
from .transport import (
    ActiveEngine,
    EngineCapabilities,
    EngineType,
    HttpTransport,
    WebSocketTransport,
)
from .live import LiveAction, LiveNotification, LiveQuery
from .auth import StaticCredentialProvider
from .value import (
    BoundExcluded,
    BoundIncluded,
    DateTime,
    Decimal,
    Duration,
    FileRef,
    FutureValue,
    GeometryCollection,
    GeometryType,
    GeometryLine,
    GeometryMultiLine,
    GeometryMultiPoint,
    GeometryMultiPolygon,
    GeometryPoint,
    GeometryPolygon,
    RangeBound,
    RangeValue,
    RecordId,
    SurrealSet,
    Table,
    Uuid,
    Value,
    ValueKind,
    escape_ident,
    quote_string,
)


comptime SDK_NAME = "surrealdb.mojo"
# Must match `version` in pixi.toml; tests/unit/test_version.mojo checks.
comptime SDK_VERSION = "0.2.0"
# Servers this SDK is tested against: 3.x and the 4.0 line.
comptime SURREALDB_COMPAT_MIN = "3.0.0"
comptime SURREALDB_COMPAT_MAX_EXCLUSIVE = "5.0.0"
