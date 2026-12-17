# Agent control

Arcy's own; Arc has nothing like it. Agents such as Claude Code drive Arcy
through an MCP server in the app. It is on by default and has a switch in
Settings ▸ Advanced.

## Connect

```sh
claude mcp add arcy -- /Applications/Arcy.app/Contents/MacOS/arcy-mcp
```

Use the path of whichever copy you run; Settings ▸ Advanced shows it. `arcy-mcp`
relays the client's stdio to `mcp.sock` in Arcy's data folder and opens Arcy
first when it isn't running. `ARCY_MCP_SOCKET` or `ODY_DATA_DIRECTORY` points it
at another copy's socket.

## Code mode

As in Cloudflare's Code Mode, the server has three tools rather than one per
action:

- `search` returns the TypeScript declarations of the `arcy` API, by section.
- `execute` runs a script as the body of an async function in a fresh
  JavaScriptCore context whose only reach outside is `arcy`. It returns the
  script's value and console output; a script runs for 60 s by default and up
  to 900 s, and a loop that never awaits is stopped after 10 s. Each console
  line also goes out as an MCP progress notification while the script runs, and
  a timed-out script still returns its log and names the calls it was waiting
  on.
- `screenshot` returns a PNG of a tab, loaded in the background or not.

The browser half of `arcy` works on the app's model: windows, Spaces, tabs as
favorites, pinned or unpinned, opening, focusing, loading in the background,
pinning, moving and archiving, and history. The page half follows Vercel Labs'
agent-browser: `tab.snapshot()` returns an accessibility tree with refs such as
`@e3`, actions take a ref or a CSS selector and fail when the element is hidden,
disabled or covered, and `read`, `eval` and `waitFor` round it out. `fill`
throws when its text didn't take, and `paste` sends a trusted paste through the
system pasteboard, restoring what it held, for editors such as Google Sheets
that draw their own text (Arcy's own).

## Where the agent works

Arcy's own. A tab an agent touched in the last four seconds has a turning
gradient around its sidebar card or favorite tile. Its page gets the same glow at
its edges and a label naming the client from its MCP `initialize` ("Claude is
working here"). Each element a click, fill, hover or select acts on gets a ring
in the page that fades after a second; it takes no pointer events, so it
doesn't change what the action hits.

## How it reaches pages

With agent access on at launch, the app starts Chromium's DevTools protocol
server on a localhost port the app picks itself, and finds the browser target
from `/json/version` there; Chromium doesn't always leave `DevToolsActivePort`
behind. Arcy's own user-data directory keeps it clear
of Chrome 136's refusal on the default one. Core reports each page's target ID,
which the page half attaches to over one browser connection. A background tab's
page has no size, so while it is hidden it gets the window's size, and any
hidden tab gets focus emulation so keys reach it; both clear once the tab
shows.

The same endpoint serves other CDP tools, such as agent-browser's `--cdp`,
Playwright MCP's `--cdp-endpoint` or Chrome DevTools MCP's `--browserUrl`, at
the port `lsof -iTCP -sTCP:LISTEN -a -c Arcy` shows.

## Limits

- The socket is the user's alone; any process of theirs can drive Arcy while
  the switch is on. There is no per-client approval yet.
- Turning the switch off stops the MCP server at once; the DevTools protocol
  server follows at the next launch.
- Snapshots leave out cross-origin iframes, and a JavaScript dialog blocks page
  calls until they time out.
