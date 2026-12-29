import { strict as check } from "node:assert"

const [sdk, helper] = process.argv.slice(2)
const { Client } = await import(sdk + "/index.js")
const { StdioClientTransport } = await import(sdk + "/stdio.js")
const client = new Client({ name: "Vetro SDK fixture", version: "1.0.0" })
const transport = new StdioClientTransport({ command: helper, args: ["--mcp"], env: {} })

async function call(name, args, fails = false) {
  const result = await client.callTool({ name, arguments: args }, undefined, { timeout: 5000 })
  check.equal(result.isError, fails)
  check.equal(result.content.length, 1)
  check.equal(result.content[0].type, "text")
  return result.content[0].text
}

async function find(name) {
  const text = await call("look", { find: name })
  const match = text.match(/^\[([0-9A-F-]{36})\] (?:field|button) (Search|Preview)$/i)
  check.ok(match)
  check.equal(match[2], name)
  return match[1]
}

try {
  await client.connect(transport)
  await client.ping({ timeout: 3000 })
  const { tools } = await client.listTools()
  check.equal(tools.length, 9)
  await check.rejects(client.callTool({ name: "approve", arguments: {} }))
  const field = await find("Search")
  const text = { target: field, text: "Train times" }
  check.match(await call("type", text), /expected number/)
  check.match(await call("type", text, true), /^Stopped/)
  const button = { target: await find("Preview") }
  check.match(await call("click", button), /No visible change/)
  check.match(await call("click", button, true), /^Stopped/)
  check.match(await call("stop", {}), /^Cancellation requested/)
} finally {
  await client.close()
}
