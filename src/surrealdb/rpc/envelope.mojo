from std.collections import List, Optional

from ..types import RpcRequest
from .methods import RpcMethod


struct RequestBuilder:
    var next_id: Int

    def __init__(out self):
        self.next_id = 1

    def new_id(mut self) -> String:
        var id = String(self.next_id)
        self.next_id += 1
        return id

    def make(
        mut self,
        method: String,
        params: Optional[List[String]] = None,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        return RpcRequest(
            id=self.new_id(),
            method=method,
            params=params,
            session=session,
            txn=txn,
        )

    def health(mut self) -> RpcRequest:
        return self.make(RpcMethod.HEALTH)

    def version(mut self) -> RpcRequest:
        return self.make(RpcMethod.VERSION)

    def use_ns_db(mut self, namespace: String, database: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[String]()
        params.append(namespace)
        params.append(database)
        return self.make(RpcMethod.USE, params=params, session=session)

    def query(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[String]()
        params.append(query)
        params.append(bindings_json)
        return self.make(RpcMethod.QUERY, params=params, session=session, txn=txn)

    def begin(mut self, session: Optional[String] = None) -> RpcRequest:
        return self.make(RpcMethod.BEGIN, session=session)

    def commit(mut self, txn: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[String]()
        params.append(txn)
        return self.make(RpcMethod.COMMIT, params=params, session=session)

    def cancel(mut self, txn: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[String]()
        params.append(txn)
        return self.make(RpcMethod.CANCEL, params=params, session=session)

    def attach(mut self, session_id: String) -> RpcRequest:
        return self.make(RpcMethod.ATTACH, session=Optional(session_id))

    def detach(mut self, session_id: String) -> RpcRequest:
        return self.make(RpcMethod.DETACH, session=Optional(session_id))
