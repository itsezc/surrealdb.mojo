# Server-Sent Events parser for the `/chat` streaming endpoint.
#
# The HTTP layer collects the whole SSE stream to EOF; this module turns that
# byte stream into a list of typed `ChatChunk` frames. It accepts the canonical
# SSE shape (`event:` / `data:` lines separated by blank lines), tolerates
# `data: [DONE]`, and skips comment (`:`) keep-alive lines. The chunk fields
# mirror the TypeScript reference SDK so the two stay wire-compatible.

from std.collections import List, Optional

from .json import JsonValue, parse_json


struct ChatChunk(Copyable, Movable):
    var delta: String
    var trace_id: Optional[String]
    var session_id: Optional[String]
    var done: Bool
    var raw: String

    def __init__(
        out self,
        delta: String,
        done: Bool,
        trace_id: Optional[String] = None,
        session_id: Optional[String] = None,
        raw: String = "",
    ):
        self.delta = delta
        self.done = done
        self.trace_id = trace_id
        self.session_id = session_id
        self.raw = raw


def parse_sse(text: String) -> List[ChatChunk]:
    var chunks = List[ChatChunk]()
    var event = String("")
    var data_lines = List[String]()

    var lines = _split_lines(text)
    for li in range(len(lines)):
        var line = lines[li]
        if len(line) == 0:
            if len(data_lines) > 0:
                chunks.append(_frame(event, _join_newline(data_lines)))
                data_lines = List[String]()
                event = String("")
            continue
        if line.startswith(":"):
            continue
        if line.startswith("event:"):
            event = String(String(line[6 : len(line)]).strip())
        elif line.startswith("data:"):
            var d = String(line[5 : len(line)])
            if len(d) > 0 and d[0:1] == " ":
                d = String(d[1 : len(d)])
            data_lines.append(d)

    # Tail flush when the stream ends without a trailing blank line.
    if len(data_lines) > 0:
        chunks.append(_frame(event, _join_newline(data_lines)))
    return chunks^


def assemble_reply(chunks: List[ChatChunk]) -> String:
    var out = String("")
    for i in range(len(chunks)):
        out += chunks[i].delta
    return out^


# --------------------------------------------------------------------------- #
# Internals                                                                    #
# --------------------------------------------------------------------------- #


def _frame(event: String, payload: String) -> ChatChunk:
    if payload == "[DONE]":
        return ChatChunk(delta="", done=True)
    if len(payload) == 0 or payload[0:1] != "{":
        # Non-JSON payload: treat the raw text as the delta.
        return ChatChunk(delta=payload, done=False, raw=payload)

    var obj = parse_json(payload)
    var trace_id = _pick(obj, "traceId", "trace_id")
    var session_id = _pick(obj, "sessionId", "session_id")
    var is_done = event == "done" or obj.get_bool_or("done", False)
    if is_done:
        return ChatChunk(
            delta="",
            done=True,
            trace_id=trace_id,
            session_id=session_id,
            raw=payload,
        )
    var delta = _pick(obj, "delta", "token")
    return ChatChunk(
        delta=delta.value() if delta else String(""),
        done=False,
        trace_id=trace_id,
        session_id=session_id,
        raw=payload,
    )


def _pick(obj: JsonValue, key_a: String, key_b: String) -> Optional[String]:
    var a = obj.get_str(key_a)
    if a:
        return a
    return obj.get_str(key_b)


def _split_lines(text: String) -> List[String]:
    var lines = List[String]()
    var start = 0
    var i = 0
    var n = len(text)
    while i < n:
        var c = text[i : i + 1]
        if c == "\n":
            var line = String(text[start:i])
            if len(line) > 0 and line[len(line) - 1 : len(line)] == "\r":
                line = String(line[0 : len(line) - 1])
            lines.append(line)
            start = i + 1
        i += 1
    if start < n:
        lines.append(String(text[start:n]))
    return lines^


def _join_newline(parts: List[String]) -> String:
    var out = String("")
    for i in range(len(parts)):
        if i > 0:
            out += "\n"
        out += parts[i]
    return out^
