/**
 * Free Self-Hosted WhatsApp Receipt Bot for Purva Enterprises & Manas Sales
 * Runs on Office Windows PC or Oracle Linux VM over Wi-Fi / Internet (₹0 fee).
 *
 * WARNING: Unofficial WhatsApp Web session — ALWAYS use a spare secondary SIM
 * and keep anti-ban delay >= 5 seconds + daily cap reasonable.
 */
const http = require('http');
const fs = require('fs');
const path = require('path');
const pino = require('pino');
const QRCode = require('qrcode');
const {
  default: makeWASocket,
  DisconnectReason,
  useMultiFileAuthState,
  fetchLatestBaileysVersion,
} = require('@whiskeysockets/baileys');

const PORT = Number(process.env.PORT || 8787);
const SECRET = String(process.env.WA_BOT_SECRET || 'purva_wa_free_2026').trim();
const MIN_DELAY_MS = Math.max(3000, Number(process.env.MIN_DELAY_MS || 5500));
const DAILY_CAP = Math.max(10, Number(process.env.DAILY_CAP || 120));
const AUTH_DIR = path.join(__dirname, 'auth_session');

let sock = null;
let status = 'starting';
let connectedPhone = null;
let latestQrText = null;
let latestQrDataUrl = null;
let startedAt = Date.now();
let dailyDateKey = '';
let dailySent = 0;

const sentDedupe = new Set();
const sendQueue = [];
let queueRunning = false;

function refreshDailyCounter() {
  const key = new Date().toISOString().slice(0, 10);
  if (dailyDateKey !== key) {
    dailyDateKey = key;
    dailySent = 0;
  }
}

function normalizeWhatsAppJid(raw) {
  let digits = String(raw || '').replace(/[^0-9]/g, '');
  if (digits.startsWith('00')) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) {
    digits = '91' + digits.slice(1);
  } else if (digits.length === 10) {
    digits = '91' + digits;
  }
  if (digits.length < 12 || digits.length > 15) return null;
  return { digits, jid: `${digits}@s.whatsapp.net` };
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function processSendQueue() {
  if (queueRunning) return;
  queueRunning = true;
  while (sendQueue.length > 0) {
    const job = sendQueue.shift();
    try {
      refreshDailyCounter();
      if (dailySent >= DAILY_CAP) {
        job.reject(new Error(`Daily Free WhatsApp cap (${DAILY_CAP}) reached`));
        continue;
      }
      if (!sock || status !== 'connected') {
        job.reject(new Error(`WhatsApp Web not connected (status: ${status})`));
        continue;
      }
      try {
        await sock.sendPresenceUpdate('composing', job.jid);
        await sleep(600 + Math.floor(Math.random() * 600));
      } catch (_) {}
      const sent = await sock.sendMessage(job.jid, { text: job.message });
      try {
        await sock.sendPresenceUpdate('paused', job.jid);
      } catch (_) {}
      dailySent += 1;
      if (job.dedupeKey) sentDedupe.add(job.dedupeKey);
      job.resolve({
        ok: true,
        to: job.digits,
        messageId: sent?.key?.id || `wa_${Date.now()}`,
        dailySent,
      });
    } catch (err) {
      job.reject(err);
    }
    const jitter = Math.floor(Math.random() * 2500);
    await sleep(MIN_DELAY_MS + jitter);
  }
  queueRunning = false;
}

function enqueueSend(digits, jid, message, dedupeKey) {
  return new Promise((resolve, reject) => {
    sendQueue.push({ digits, jid, message, dedupeKey, resolve, reject });
    processSendQueue();
  });
}

async function startWhatsApp() {
  if (!fs.existsSync(AUTH_DIR)) fs.mkdirSync(AUTH_DIR, { recursive: true });
  const { state, saveCreds } = await useMultiFileAuthState(AUTH_DIR);
  const { version } = await fetchLatestBaileysVersion().catch(() => ({
    version: undefined,
  }));

  status = 'connecting';
  sock = makeWASocket({
    version,
    auth: state,
    logger: pino({ level: 'silent' }),
    printQRInTerminal: true,
    browser: ['Purva ERP Office', 'Chrome', '1.0.0'],
  });

  sock.ev.on('creds.update', saveCreds);

  sock.ev.on('connection.update', async (update) => {
    const { connection, lastDisconnect, qr } = update;
    if (qr) {
      status = 'qr_ready';
      connectedPhone = null;
      latestQrText = qr;
      try {
        latestQrDataUrl = await QRCode.toDataURL(qr, { width: 320, margin: 2 });
      } catch (_) {
        latestQrDataUrl = null;
      }
      console.log(`[QR READY] Open http://localhost:${PORT}/qr in your browser or check inside the app to scan.`);
    }
    if (connection === 'open') {
      status = 'connected';
      latestQrText = null;
      latestQrDataUrl = null;
      const rawId = sock.user?.id || '';
      connectedPhone = rawId.split(':')[0].split('@')[0] || 'linked';
      console.log(`[CONNECTED] WhatsApp Linked as +${connectedPhone}`);
    } else if (connection === 'close') {
      connectedPhone = null;
      const code = lastDisconnect?.error?.output?.statusCode;
      const loggedOut = code === DisconnectReason.loggedOut;
      console.log(`[DISCONNECTED] code=${code}, loggedOut=${loggedOut}`);
      if (loggedOut) {
        status = 'logged_out';
        try {
          fs.rmSync(AUTH_DIR, { recursive: true, force: true });
        } catch (_) {}
        setTimeout(startWhatsApp, 3000);
      } else {
        status = 'reconnecting';
        setTimeout(startWhatsApp, 4000);
      }
    }
  });
}

function sendJson(res, code, data) {
  res.writeHead(code, {
    'Content-Type': 'application/json',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, x-purva-key',
  });
  res.end(JSON.stringify(data));
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, x-purva-key',
    });
    return res.end();
  }

  refreshDailyCounter();
  const cleanUrl = (req.url || '/').split('?')[0];

  if (cleanUrl === '/health') {
    return sendJson(res, 200, {
      ok: true,
      connected: status === 'connected',
      status,
      phone: connectedPhone,
      qrDataUrl: latestQrDataUrl,
      dailySent,
      dailyCap: DAILY_CAP,
      uptimeSec: Math.floor((Date.now() - startedAt) / 1000),
    });
  }

  if (cleanUrl === '/qr') {
    const wantsJson =
      (req.headers.accept || '').includes('application/json') ||
      (req.url || '').includes('format=json');
    if (wantsJson) {
      return sendJson(res, 200, {
        ok: true,
        connected: status === 'connected',
        status,
        phone: connectedPhone,
        qrDataUrl: latestQrDataUrl,
        qrText: latestQrText,
      });
    }
    const html = `<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="refresh" content="6"><title>Purva Free WhatsApp Bot QR</title></head>
<body style="font-family:sans-serif;display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:100vh;background:#f8fafc;">
  <h2>Purva Free WhatsApp Auto-Receipt Bot</h2>
  <p>Status: <b>${status}</b> ${connectedPhone ? `(+${connectedPhone})` : ''}</p>
  ${
    status === 'connected'
      ? '<p style="color:#15803d;font-weight:bold;">WhatsApp is linked and ready! Leave this window running.</p>'
      : latestQrDataUrl
      ? `<img src="${latestQrDataUrl}" style="border:8px solid #fff;border-radius:12px;box-shadow:0 4px 16px rgba(0,0,0,.1)"/><p>Open WhatsApp on your spare SIM phone &rarr; Linked Devices &rarr; Scan QR</p>`
      : '<p>Generating QR code... refreshing automatically.</p>'
  }
</body></html>`;
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    return res.end(html);
  }

  if (cleanUrl === '/send' && req.method === 'POST') {
    const key = String(req.headers['x-purva-key'] || '').trim();
    if (SECRET && key !== SECRET) {
      return sendJson(res, 401, { ok: false, error: 'Unauthorized (wrong secret key)' });
    }
    let bodyRaw = '';
    req.on('data', (chunk) => {
      bodyRaw += chunk;
    });
    req.on('end', async () => {
      try {
        const body = JSON.parse(bodyRaw || '{}');
        const normalized = normalizeWhatsAppJid(body.to);
        if (!normalized) {
          return sendJson(res, 400, { ok: false, error: 'Invalid recipient phone' });
        }
        const message = String(body.message || '').trim();
        if (!message) {
          return sendJson(res, 400, { ok: false, error: 'Empty message' });
        }
        const dedupeKey = String(body.dedupeKey || '').trim();
        if (dedupeKey && sentDedupe.has(dedupeKey)) {
          return sendJson(res, 200, {
            ok: true,
            deduplicated: true,
            to: normalized.digits,
          });
        }
        const out = await enqueueSend(
          normalized.digits,
          normalized.jid,
          message,
          dedupeKey,
        );
        return sendJson(res, 200, out);
      } catch (err) {
        return sendJson(res, 500, {
          ok: false,
          error: err?.message || 'WhatsApp bot send failed',
        });
      }
    });
    return;
  }

  return sendJson(res, 404, { ok: false, error: 'Not found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Purva Free WhatsApp Bot listening on http://0.0.0.0:${PORT}`);
  startWhatsApp().catch((e) => console.error('Startup error:', e));
});
