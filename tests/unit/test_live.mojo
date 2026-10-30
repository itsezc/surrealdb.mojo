from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true
from std.collections import List, Optional
from sys.ffi import external_call

from surrealdb import (
    LiveAction,
    LiveNotification,
    RecordId,
    Uuid,
    Value,
    encode_json_value,
    encode_value,
)
from surrealdb.transport._socket import tcp_close, tcp_write_all
from surrealdb.transport.websocket import WebSocketTransport, _json_envelope_id


comptime _QID = "01890a5d-ac96-774b-bcce-b302099a8057"


def _notification(id: Value) -> Value:
    """A notification message as the server sends it: no `id` at the top,
    the live query's id inside `result`."""
    var body = Value.object()
    body.put("n", 1)
    var inner = Value.object()
    inner.put("id", id)
    inner.put("action", String("CREATE"))
    inner.put("record", Value(RecordId("person", "a")))
    inner.put("result", body)
    var message = Value.object()
    message.put("result", inner)
    return message^


def test_from_value_reads_cbor_and_json_ids():
    var n = LiveNotification.from_value(_notification(Value(Uuid(_QID)))["result"])
    assert_equal(n.query_id, _QID)
    assert_equal(n.action, LiveAction.CREATE)
    assert_equal(n.record.as_record_id().to_string(), "person:a")
    assert_equal(n.result["n"].as_int(), 1)
    assert_equal(n.session, "")
    assert_false(n.is_killed())
    var j = LiveNotification.from_value(_notification(Value(String(_QID)))["result"])
    assert_equal(j.query_id, _QID)


def test_from_value_rejects_other_objects():
    with assert_raises():
        _ = LiveNotification.from_value(Value(1))
    var o = Value.object()
    o.put("id", String("x"))
    with assert_raises():
        _ = LiveNotification.from_value(o)


def test_json_envelope_id_is_top_level():
    """The nested `result.id` of a JSON notification was taken for the
    envelope id, so notifications were returned as responses."""
    var text = encode_json_value(_notification(Value(String(_QID))))
    assert_false(_json_envelope_id(List[UInt8](text.as_bytes())).__bool__())
    var resp = String('{"id":"7","result":{"id":"x"}}')
    assert_equal(_json_envelope_id(List[UInt8](resp.as_bytes())).value(), "7")


def test_notifications_are_queued_and_filtered():
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    assert_true(ws._queue_if_notification(encode_value(_notification(Value(Uuid(_QID))))))
    var other = "11111111-2222-4333-8444-555555555555"
    assert_true(ws._queue_if_notification(encode_value(_notification(Value(Uuid(other))))))
    # Responses and errors are not notifications.
    var resp = Value.object()
    resp.put("id", String("1"))
    resp.put("result", 2)
    assert_false(ws._queue_if_notification(encode_value(resp)))
    var err = Value.object()
    err.put("error", Value.object())
    assert_false(ws._queue_if_notification(encode_value(err)))
    # Not connected, so nothing is read from a socket.
    assert_equal(ws.next_notification(0, Optional(String(other))).value().query_id, other)
    assert_equal(ws.next_notification(0).value().query_id, _QID)
    assert_false(ws.next_notification(0).__bool__())


def test_a_timeout_ends_the_wait_while_other_notifications_stream_in():
    """Waiting for one live query while another kept the socket readable
    never returned: frames for the other query looped straight back into
    another read, so the deadline was never checked."""
    var fds = List[Int32](length=2, fill=0)
    assert_equal(external_call["socketpair", Int32](Int32(1), Int32(1), Int32(0), fds.unsafe_ptr()), 0)
    var other = "11111111-2222-4333-8444-555555555555"
    var payload = encode_value(_notification(Value(Uuid(other))))
    assert_true(len(payload) < 126)
    var frames = List[UInt8]()
    # Unmasked server frames; about 6 KB, so more than one 4 KB read
    # but under the smallest default socket buffer.
    while len(frames) < 6000:
        frames.append(UInt8(0x82))
        frames.append(UInt8(len(payload)))
        frames.extend(payload.copy())
    tcp_write_all(fds[1], Span(frames))
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    ws.fd = fds[0]
    ws.connected = True
    assert_false(ws.next_notification(0, Optional(String(_QID))).__bool__())
    # One read past the deadline, not a drain of everything on the socket.
    assert_true(len(ws.pending_notifications) > 0)
    assert_true(len(ws.pending_notifications) < len(frames) // (len(payload) + 2))
    ws.connected = False
    tcp_close(fds[0])
    tcp_close(fds[1])


def test_a_frame_already_on_the_socket_is_finished_after_the_deadline():
    """With a 0 timeout, one 4 KB read left a larger notification half
    read, so poll_notifications() missed it although it had all arrived."""
    var fds = List[Int32](length=2, fill=0)
    assert_equal(external_call["socketpair", Int32](Int32(1), Int32(1), Int32(0), fds.unsafe_ptr()), 0)
    var body = Value.object()
    body.put("blob", String("x") * 6000)
    var inner = Value.object()
    inner.put("id", Value(Uuid(_QID)))
    inner.put("action", String("CREATE"))
    inner.put("record", Value(RecordId("person", "a")))
    inner.put("result", body)
    var message = Value.object()
    message.put("result", inner)
    var payload = encode_value(message)
    var frame = List[UInt8]()
    frame.append(UInt8(0x82))
    frame.append(UInt8(126))
    frame.append(UInt8(len(payload) >> 8))
    frame.append(UInt8(len(payload) & 0xFF))
    frame.extend(payload.copy())
    tcp_write_all(fds[1], Span(frame))
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    ws.fd = fds[0]
    ws.connected = True
    var got = ws.next_notification(0, Optional(String(_QID)))
    assert_true(got.__bool__())
    assert_equal(got.value().result["blob"].as_string().byte_length(), 6000)
    ws.connected = False
    tcp_close(fds[0])
    tcp_close(fds[1])


def test_taking_notifications_returns_a_snapshot():
    """poll_notifications() looped on next_notification(0), and each call
    read the socket again, so a steady stream kept it from returning."""
    var fds = List[Int32](length=2, fill=0)
    assert_equal(external_call["socketpair", Int32](Int32(1), Int32(1), Int32(0), fds.unsafe_ptr()), 0)
    var payload = encode_value(_notification(Value(Uuid(_QID))))
    var frames = List[UInt8]()
    while len(frames) < 6000:
        frames.append(UInt8(0x82))
        frames.append(UInt8(len(payload)))
        frames.extend(payload.copy())
    var total = len(frames) // (len(payload) + 2)
    tcp_write_all(fds[1], Span(frames))
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    ws.fd = fds[0]
    ws.connected = True
    var first = ws.take_notifications()
    assert_true(len(first) > 0 and len(first) < total)
    assert_equal(len(ws.pending_notifications), 0)
    # The rest comes with later calls.
    var seen = len(first)
    for _ in range(10):
        seen += len(ws.take_notifications())
    assert_equal(seen, total)
    ws.connected = False
    tcp_close(fds[0])
    tcp_close(fds[1])


def test_a_dropped_connection_is_not_silently_reopened():
    """After the peer went away, the next request opened a new socket with
    none of the session's namespace, database or authentication."""
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    ws.opened = True
    ws.receive_buffer.append(UInt8(0x82))
    ws._drop_connection()
    assert_equal(len(ws.receive_buffer), 0)
    with assert_raises(contains="connect the client again"):
        _ = ws.round_trip(List[UInt8]())


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
