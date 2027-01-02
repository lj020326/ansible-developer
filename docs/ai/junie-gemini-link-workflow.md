
# Junie Gemini Link Workflow
https://gemini.google.com/app/dde5b9f5bbac70e2

---

> User prompt: when sharing a gemini chat link with the PyCharm Jetbrains Air AI - Junie appears to start an internal browser to bring up the link - which succeeds - however, how to get the agent to actually view / load the rendered content from the internal browser before I close the newly created tab to get back to the agent tab?

Response: You can’t reliably rely on a browser-open action to feed rendered DOM back into Junie inside JetBrains Air—opening a tab is a display/navigation side effect, not an automatic "read this tab and return to agent" handoff. And with a Gemini chat share link specifically, there’s an extra catch: shared Gemini threads are often client-rendered/auth- or visibility-gated web apps, so even when a browser window renders them for you, a headless fetcher or agent tool may see an empty shell, login wall, or blocked scrape.

## 1. Stop relying on the tab handoff (use a direct text bridge)
If the goal is to get the chat’s content into Junie before switching back:
- **Paste the transcript/summary directly into the Air prompt** (or drop it into a scratch/notes file in the project, like .junie/ or a temporary markdown note, and reference it). That bypasses both browser-tab lifecycle quirks and Gemini share-page rendering.
- **Ask for structured extraction first:** If the Gemini chat is huge, export/copy the relevant decisions, constraints, diffs, and open questions rather than the whole thread so you don’t burn context.

## 2. If you must let Junie pull web content automatically
Check what capabilities are actually wired into your Air/Junie setup rather than expecting the internal browser tab to pipe back:
- **MCP / fetch tools:** JetBrains Air shares MCP servers across agents (configured under Settings | AI | Air | MCP Servers or Junie’s MCP config, and inspectable with /mcp). A browser/Playwright/fetch MCP server can actually read rendered text back to the agent—provided the target URL doesn’t block automated access or require your session cookies.
- **Check permissions/modes:** In Junie, tool/command execution can be gated by approval settings (e.g., Safe/Auto/Brave in AI Assistant/Junie flows), so verify it isn’t waiting on an approval or falling back to "open link" when no reader tool succeeds.

## 3. Why closing the tab feels like losing the context
If opening the link spawns a separate browser tab/view, closing it doesn't "commit" anything to the agent's context window unless a tool explicitly returned the page text into the session transcript. Treat the browser tab as strictly for your inspection; anything Junie needs to act on has to come back as text, a file in the workspace, or an MCP tool response.

## 4. Practical workflow for Gemini → PyCharm/Air
Open the Gemini share link yourself (or copy directly from Gemini).
Save the distilled spec/context into a repo-local note (or paste into the Air prompt).
Close the extra tab and run Junie in Plan or Default mode against that artifact.

## Sources
- [Junie in JetBrains Air](https://junie.jetbrains.com/docs/junie-in-air.html)
- [Junie by JetBrains | AI Assistant Documentation](https://www.jetbrains.com/help/ai-assistant/junie-agent.html)

---

> User prompt: How do I configure a shared MCP browser or web-reader server for Junie in JetBrains Air (Settings | AI | Air | MCP Servers)?
Response: You can share a browser or web-reader MCP server across Junie and other Air agents by adding it to ~/.jetbrains/mcp/mcp.json via Air’s settings. Because Gemini share links rely on client-side rendering, a headless Playwright MCP server (@playwright/mcp) works much better than a basic HTTP fetch server.

## 1. Open the shared Air MCP config

1. In PyCharm, open **Settings | AI | Air | MCP Servers**.
2. Click **Edit MCPs**. This opens `~/.jetbrains/mcp/mcp.json`.

## 2. Add a browser or fetch server
Add your server under the mcpServers object. Two common options:
```json
{
  "mcpServers": {
    "playwright": {
      "command": "npx",
      "args": ["-y", "@playwright/mcp@latest", "--headless"]
    },
    "fetch": {
      "command": "uvx",
      "args": ["mcp-server-fetch"]
    }
  }
}
```

- **playwright**: Launches a headless browser so it can execute JavaScript and read rendered DOM/accessibility snapshots—the right choice for SPAs and Gemini share pages.
- **fetch**: Lighter and faster for plain docs/HTML pages, though it will miss client-rendered content. (Use one or the other for a given task so the agent doesn't pick the wrong tool.)

## 3. Reload and enable it
1. Save `~/.jetbrains/mcp/mcp.json`.
2. Back in **Settings | AI | Air | MCP Servers**, click Reload.
3. Confirm the server’s checkbox is selected (Air enables new servers by default) and click **OK**.
4. **Start a new Air session** so Junie picks up the newly registered tools.

## 4. Verify inside Junie
Run `/mcp` in a Junie session to verify the server shows up as **Active** (and isn't stuck on Failed or missing npx/uvx on PATH).

**Quick caveat on Gemini share links**: Even with Playwright, if a share URL sits behind a Google sign-in wall or bot check, headless mode won't have your browser cookies. Dropping --headless lets it open a visible window where you can sign in once—or you can keep using a local .junie/ markdown scratch note for auth-gated threads.

## Sources
- [Add and configure MCP servers - JetBrains Junie](https://junie.jetbrains.com/docs/junie-cli-mcp-configuration.html)
