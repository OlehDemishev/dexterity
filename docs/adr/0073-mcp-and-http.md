# 0073. The MCP server and the HTTP door offer what `dex` offers

Status: Accepted, 2026-12-31. Narrows ADR-0016 for `mcp` and `http`; settles D2 and D3 of #39.

## Context

ADR-0016 let MCP read everything and HTTP save rules that run no code. But `listRules` returns the text of scripts (D2), and a
rule of several "send shortcut" actions, saved and run over HTTP, is as good as code (D3). An agent's words and a local
program's requests are not the user's.

## Decision

`mcp` and `http` may send only `getStatus`, `runRule`, `holdAwake` and `releaseAwake`. Every other command is denied: no rule
contents, nothing saved, no keys. Both reach the engine only through the `dex` verbs (ADR-0069): state, the names of the rules
that allow being run from outside, running one of those, Keep Awake.

MCP: `Dexterity mcp` speaks MCP over stdio and asks the running app over the `dex` socket. Off until switched on in General.
Whatever changes or runs is asked of the user first, in a panel with no default button; no answer in 60 s is a no. One question
at a time.

HTTP: off by default; 127.0.0.1 only; a random token in a file only the user can read; `POST /dex` with the arguments as a
JSON array. A request with an `Origin` header or another `Host` is refused, so no web page can use it. A rule run this way must
allow being run from outside and run no code.

## Consequences

An agent cannot write rules through Dexterity: it edits the files, where code rules wait for approval (ADR-0034). More verbs
need their own decision.
