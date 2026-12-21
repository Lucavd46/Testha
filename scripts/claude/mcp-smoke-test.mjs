#!/usr/bin/env node
// Test de fumée d'un serveur MCP stdio : initialize -> tools/list -> (optionnel) tools/call.
// Usage : node scripts/claude/mcp-smoke-test.mjs '<json calls>' -- <commande> [args...]
//   <json calls> : tableau [{"name":"outil","arguments":{...}}] (peut être "[]").
// Sortie : nom des outils exposés, puis le résultat (tronqué) de chaque appel.
// Code retour 0 si le serveur répond à initialize et tools/list et que chaque appel
// renvoie un résultat sans isError ; 1 sinon.
import { spawn } from 'node:child_process';

const sep = process.argv.indexOf('--');
if (sep < 0 || sep + 1 >= process.argv.length) {
  console.error("usage: mcp-smoke-test.mjs '<json calls>' -- <cmd> [args...]");
  process.exit(2);
}
const calls = JSON.parse(process.argv[2] || '[]');
const [cmd, ...args] = process.argv.slice(sep + 1);
const child = spawn(cmd, args, { stdio: ['pipe', 'pipe', 'inherit'] });

let buf = '';
const pending = new Map();
child.stdout.on('data', (d) => {
  buf += d.toString();
  let i;
  while ((i = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, i).trim();
    buf = buf.slice(i + 1);
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { continue; }
    if (msg.id != null && pending.has(msg.id)) {
      pending.get(msg.id)(msg);
      pending.delete(msg.id);
    }
  }
});

let nextId = 1;
function request(method, params, timeoutMs = 60000) {
  const id = nextId++;
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
  return new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new Error(`timeout ${method}`)), timeoutMs);
    pending.set(id, (m) => { clearTimeout(t); resolve(m); });
  });
}

let ok = true;
try {
  const init = await request('initialize', {
    protocolVersion: '2025-06-18',
    capabilities: {},
    clientInfo: { name: 'mcp-smoke-test', version: '1.0.0' },
  });
  if (init.error) throw new Error('initialize: ' + JSON.stringify(init.error));
  console.log(`server: ${init.result.serverInfo?.name} ${init.result.serverInfo?.version}`);
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) + '\n');
  const list = await request('tools/list', {});
  if (list.error) throw new Error('tools/list: ' + JSON.stringify(list.error));
  console.log(`tools (${list.result.tools.length}): ${list.result.tools.map((t) => t.name).join(', ')}`);
  for (const c of calls) {
    const r = await request('tools/call', c, 120000);
    const text = r.error
      ? 'ERROR ' + JSON.stringify(r.error)
      : (r.result.content || []).map((x) => x.text ?? `[${x.type}]`).join('\n');
    if (r.error || r.result?.isError) ok = false;
    console.log(`--- ${c.name}${r.result?.isError ? ' (isError)' : ''}\n${text.slice(0, 1500)}`);
  }
} catch (e) {
  ok = false;
  console.error('FAIL:', e.message);
}
child.kill();
process.exit(ok ? 0 : 1);
