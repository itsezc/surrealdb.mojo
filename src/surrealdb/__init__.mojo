from .client import (
    AsyncSessionHandle,
    AsyncSurrealClient,
    AsyncTransactionHandle,
    SessionHandle,
    SurrealClient,
    TransactionHandle,
)
from .cbor import CborCodec, CborTags, encode_none
from .errors import (
    SurrealErrorInfo,
    SurrealErrorKind,
    fail,
    fail_auth,
    fail_connection,
    fail_decode,
    fail_protocol,
    fail_query,
    fail_rpc,
    fail_unsupported_feature,
)
from .types import (
    ClientOptions,
    ConnectOptions,
    HeaderMap,
    QueryResultChunk,
    ReconnectPolicy,
    RpcErrorObject,
    RpcRequest,
    RpcResponse,
)
from .query_builder import QueryBuilder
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
comptime SDK_VERSION = "0.1.0"
comptime SURREALDB_COMPAT_MIN = "3.0.0"
comptime SURREALDB_COMPAT_MAX_EXCLUSIVE = "4.0.0"
