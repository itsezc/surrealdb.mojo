from .client import (
    AsyncSessionHandle,
    AsyncSurrealClient,
    AsyncTransactionHandle,
    SessionHandle,
    SurrealClient,
    TransactionHandle,
)
from .cbor import CborCodec, CborTags, CborValueDecoder, CborValueEncoder, DecodedValue, encode_none
from .json import JsonCodec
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
from .query import (
    BoundQuery,
    DeleteBuilder,
    InsertBuilder,
    LiveBuilder,
    MutateBuilder,
    Mutation,
    Output,
    QueryExecutor,
    RelateBuilder,
    RunBuilder,
    SelectBuilder,
    auth_query,
    bind_all,
    bound,
    kill_query,
)
from .value import SurrealValue, ValueKind
from .transport import (
    ActiveEngine,
    EngineCapabilities,
    EngineType,
    HttpTransport,
    LiveNotificationRaw,
    WebSocketTransport,
)
from .live import LiveNotification, LiveQuery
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
    GeometryLine,
    GeometryMultiLine,
    GeometryMultiPoint,
    GeometryMultiPolygon,
    GeometryPoint,
    GeometryPolygon,
    RangeValue,
    RecordId,
    SurrealSet,
    Table,
    Uuid,
)


comptime SDK_NAME = "surrealdb.mojo"
comptime SDK_VERSION = "0.2.0"
comptime SURREALDB_COMPAT_MIN = "3.0.0"
comptime SURREALDB_COMPAT_MAX_EXCLUSIVE = "4.0.0"
