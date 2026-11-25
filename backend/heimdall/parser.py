"""Pure parsing: no identity guesses, filesystem access, or database writes."""
import re
from dataclasses import dataclass, field
from datetime import datetime, timezone, tzinfo


@dataclass
class Event:
    kind: str
    occurred_at: str | None
    data: dict = field(default_factory=dict)


PREFIX = re.compile(r"^(\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2}):\s*(.*)$")
PATTERNS = [
    ("connect", r"PlayFab listen socket child connected to remote player (?P<playfab_id>\S+)"),
    ("platform", r"PlayFab socket with remote ID playfab/(?P<playfab_id>\S+) received local Platform ID (?P<platform_id>\S+)"),
    ("handshake", r"Got handshake from client playfab/(?P<playfab_id>\S+)"),
    ("character", r"Got character ZDOID from (?P<name>.+?) : (?P<zdoid>-?\d+:\d+)"),
    ("disconnect_id", r"PlayFab (?:socket with remote ID playfab/|connection lost for remote player )(?P<playfab_id>\S+) (?:disconnected|closed)"),
    ("rpc_disconnect", r"^RPC_Disconnect\b"),
    ("socket_dispose", r"^ZPlayFabSocket::Dispose\. State: CLOSED"),
    ("restart", r"^(?:Starting server\b|Valheim version:|Initializing world generator\b)"),
    ("shutdown", r"^(?:Shutting down server\b|Server shutting down\b)"),
]


def parse_line(line: str, tz: tzinfo) -> Event | None:
    message = line.strip().lstrip("\ufeff")
    occurred_at = None
    if match := PREFIX.match(message):
        message = match[2]
        try:
            local = datetime.strptime(match[1], "%m/%d/%Y %H:%M:%S")
            first, second = local.replace(tzinfo=tz, fold=0), local.replace(tzinfo=tz, fold=1)
            # Offset-free times in a DST fold/gap cannot identify one UTC instant.
            if first.utcoffset() == second.utcoffset():
                occurred_at = first.astimezone(timezone.utc).isoformat()
        except ValueError:
            pass  # Keep usable evidence, explicitly without a valid log timestamp.
    if match := re.search(r"(?:active with |now )(\d+) player\(s\)", message):
        kind = "count"
        if message.startswith("Session "):
            kind = "active"
        elif message.startswith("Player connection lost"):
            kind = "disconnect_count"
        elif message.startswith("Player joined"):
            kind = "join_count"
        return Event(kind, occurred_at, {"count": int(match[1])})
    for kind, pattern in PATTERNS:
        if match := re.search(pattern, message):
            return Event(kind, occurred_at, match.groupdict())
    return None
