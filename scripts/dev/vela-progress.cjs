// Read-only viewer for Vela's Claude Code session. No network or child processes.
// Set VELA_SESSION_LOG to follow a local log. --once: snapshot. --stream: receive Claude JSONL on stdin.
const fs = require('node:fs');
const path = require('node:path');
const { StringDecoder } = require('node:string_decoder');
const { createInterface } = require('node:readline');
const stream = process.argv.includes('--stream');
const once = process.argv.includes('--once');
const file = process.env.VELA_SESSION_LOG;
if (!stream && !file) {
  console.error('Set VELA_SESSION_LOG to a local session file or use --stream to read from stdin.');
  process.exit(1);
}
const calls = new Map();
const clean = s => String(s ?? '').replace(/[\u0000-\u001f\u007f-\u009f]/g, ' ')
  .replace(/sk-ant-[\w-]+/g, '[redacted]').trim();
const clock = t => new Date(t || Date.now()).toLocaleTimeString('en-GB');
let editCount = 0, blocked = 0, reads = 0, failed = 0, lastDenied = '', recent = [];
let snapshot = !stream;
function show(t, message) {
  const line = clock(t) + '  ' + clean(message);
  if (snapshot) {
    recent.push(line);
    if (recent.length > 6) recent.shift();
  } else console.log(line);
}
function parse(line) {
  let e;
  try { e = JSON.parse(line); } catch { return; }
  const t = e.timestamp;
  if (e.type === 'cost-state' && typeof e.totalCostUSD === 'number') {
    show(t || e.startTime + e.totalDuration, 'Session cost estimate $' + e.totalCostUSD.toFixed(2) +
      ' | lines added ' + e.totalLinesAdded + ' | lines removed ' + e.totalLinesRemoved);
    return;
  }
  if (e.type === 'system' && e.subtype === 'init')
    show(t, 'Started ' + clean(e.model) + ' | permissions ' + clean(e.permissionMode));
  if (e.type === 'system' && e.subtype === 'permission_denied')
    show(t, 'Permission denied for ' + clean(e.tool_name || 'a tool'));
  if (e.type === 'system' && e.subtype === 'api_retry') show(t, 'Retrying API request');
  if (e.type === 'result') {
    show(t, 'Finished | ' + clean(e.subtype) + (typeof e.total_cost_usd === 'number'
      ? ' | estimated API cost $' + e.total_cost_usd.toFixed(3) : ''));
    if (e.result) console.log(clean(e.result));
    if (e.is_error) process.exitCode = 1;
    return;
  }
  if (!['user', 'assistant'].includes(e.type) || !Array.isArray(e.message?.content)) return;
  for (const part of e.message.content) {
    if (part.type === 'text' && e.type === 'user' && /^\[Request interrupted by user/.test(part.text)) {
      show(t, 'Session interrupted by user');
      continue;
    }
    if (part.type === 'tool_use') {
      const name = clean(part.name);
      const target = path.win32.basename(clean(part.input?.file_path)).slice(0,100);
      const label = (name + ' ' + target).trim();
      const edit = ['Write', 'Edit', 'MultiEdit', 'NotebookEdit'].includes(name);
      calls.set(part.id, { name, label, edit });
      show(t, 'Requested ' + label);
    } else if (part.type === 'tool_result') {
      const c = calls.get(part.tool_use_id);
      if (!c) continue;
      calls.delete(part.tool_use_id);
      if (part.is_error) {
        const denied = /permission|approval|not granted|blocked|denied|can.t be checked|review dynamic workflow/i.test(JSON.stringify(part.content));
        if (denied) { blocked++; lastDenied = c.label; } else failed++;
        show(t, (denied ? 'BLOCKED  ' : 'FAILED  ') + c.label);
      } else if (c.edit) { editCount++; show(t, 'Saved ' + c.label); }
      else if (c.name === 'Read') reads++;
      else if (['Workflow','Bash','PowerShell'].includes(c.name)) show(t, 'Returned ' + c.name);
    } else if (stream && e.type === 'assistant' && part.type === 'text') {
      show(t, clean(part.text).slice(0,300));
    }
  }
}
if (stream) {
  console.log('Waiting for Claude events. No API calls are made by this viewer.');
  createInterface({input: process.stdin, crlfDelay: Infinity}).on('line',parse);
} else {
  console.log('Vela | local session log only | no API requests');
  let offset = 0, pending = '', decoder = new StringDecoder('utf8'), idle = 0;
  function poll() {
    let fd;
    try {
      fd = fs.openSync(file,'r');
      const stat = fs.fstatSync(fd);
      if (stat.size < offset) throw new Error('Log changed. Restart this viewer.');
      const buf = Buffer.alloc(Math.min(65536,stat.size-offset));
      while (offset < stat.size) {
        const n = fs.readSync(fd,buf,0,Math.min(buf.length,stat.size-offset),offset);
        if (!n) break;
        offset += n;
        const lines = (pending + decoder.write(buf.subarray(0,n))).split('\n');
        pending = lines.pop();
        for (const line of lines) parse(line);
      }
      if (snapshot) {
        console.log('Main session | ' + reads + ' reads | ' + editCount + ' confirmed edit/write calls | ' +
          blocked + ' blocked calls | ' + failed + ' other tool errors');
        if (lastDenied) console.log('Last blocked action: ' + lastDenied);
        console.log(recent.join('\n'));
        console.log('Last log update: ' + stat.mtime.toLocaleString());
        if (!once) console.log('Following updates. Ctrl+C here only stops the viewer.');
        snapshot = false;
      }
      const seconds = Math.floor((Date.now() - stat.mtimeMs) / 1000);
      if (!once && seconds >= 30 && Date.now()-idle > 30000) {
        idle = Date.now();
        console.log('No log updates for ' + seconds + 's. Check the original terminal for completion.');
      }
    } catch (err) {
      console.error('Could not follow this local session log. ' + clean(err.code || err.message));
      process.exitCode = 1;
    } finally { if (fd !== undefined) fs.closeSync(fd); }
    if (!once && !process.exitCode) setTimeout(poll,1500);
  }
  poll();
}
