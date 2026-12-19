import { execFileSync, spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const PACKAGE_DIR = fileURLToPath(new URL('.', import.meta.url));
const CACHE_MS = 30000;
const WIRE_VERSION = '1.7.1';

function formatAmount(amount) {
  const value = Number(amount);
  if (!Number.isFinite(value)) return String(amount);
  return value.toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

function walletsText(wallets) {
  if (!Array.isArray(wallets) || wallets.length === 0) return null;
  return wallets.map((wallet) => {
    const symbol = wallet.currency === 'USD' ? '$' : '¥';
    return symbol + formatAmount(wallet.balance);
  }).join(' · ');
}

function bonusText(wallets) {
  if (!Array.isArray(wallets) || wallets.length === 0) return '';
  const totals = new Map();
  for (const wallet of wallets) {
    const value = Number(wallet.balance);
    if (!Number.isFinite(value) || value <= 0) continue;
    const currency = wallet.currency === 'USD' ? 'USD' : 'CNY';
    totals.set(currency, (totals.get(currency) ?? 0) + value);
  }
  if (totals.size === 0) return '';
  return [...totals].map(([currency, value]) => {
    const symbol = currency === 'USD' ? '$' : '¥';
    return '+' + symbol + formatAmount(value.toFixed(2));
  }).join(' ');
}

function wireLocale() {
  const locale = Intl.DateTimeFormat().resolvedOptions().locale || 'en';
  return /^zh/i.test(locale) ? 'zh_CN' : 'en_US';
}

/**
 * Windows Desktop half of the whale-girl desktop pet.
 *
 * The Harness renderer is a normal window and cannot draw outside its bounds, so the pet
 * is a separate always-on-top WPF window (desktop-pet.ps1) with its own tiny loopback
 * state endpoint. The Client half is skipped on Windows Desktop for this reason.
 */
export function apply(ctx) {
  if (process.platform !== 'win32') return;
  const profileName = ctx.get('profileContext')?.name ?? process.env.DSH_PROFILE;
  if (profileName !== 'desktop') return;

  const token = randomBytes(24).toString('hex');
  const statePath = `/whale-girl-hud/${token}/state`;

  ctx.effect(() => {
    let disposed = false;
    let child = null;
    let inflight = null;
    let cache = { at: 0, data: { phase: 'loading', balance: '', bonus: '', updatedAt: 0 } };

    const readAccount = async () => {
      const account = ctx.get('deepseekAccount');
      if (!account) return { phase: 'unavailable', balance: '', bonus: '', updatedAt: 0 };
      let view;
      try {
        view = await account.getState();
      } catch (_error) {
        return { phase: 'unavailable', balance: '', bonus: '', updatedAt: 0 };
      }
      if (!view || view.status !== 'credential-stored') {
        return { phase: 'signed-out', balance: '', bonus: '', updatedAt: 0 };
      }
      let balance;
      try {
        balance = await account.getBalance({
          version: WIRE_VERSION,
          locale: wireLocale(),
          timezoneOffsetSeconds: -new Date().getTimezoneOffset() * 60,
        });
      } catch (_error) {
        return { phase: 'unavailable', balance: '', bonus: '', updatedAt: 0 };
      }
      if (balance === null || balance === undefined) {
        return { phase: 'signed-out', balance: '', bonus: '', updatedAt: 0 };
      }
      if (balance.status !== 'ready') {
        return { phase: 'unavailable', balance: '', bonus: '', updatedAt: 0 };
      }
      return {
        phase: 'ready',
        balance: walletsText(balance.value) ?? '—',
        bonus: bonusText(balance.bonusWallets),
        updatedAt: Date.now(),
      };
    };

    const refresh = () => {
      if (inflight !== null) return;
      inflight = (async () => {
        const next = await readAccount();
        if (disposed) return;
        if (next.phase === 'unavailable' && cache.data.phase === 'ready') {
          // Keep the last known credit through a transient Platform failure.
          cache = { at: Date.now(), data: cache.data };
        } else {
          cache = { at: Date.now(), data: next };
        }
      })().finally(() => {
        inflight = null;
      });
    };

    const getBalanceState = () => {
      if (Date.now() - cache.at >= CACHE_MS) refresh();
      return cache.data;
    };

    const isAnyAgentRunning = () => {
      try {
        const agents = ctx.get('agents');
        if (!agents || typeof agents.list !== 'function') return false;
        const list = agents.list();
        if (!list) return false;
        const iterable = typeof list.values === 'function' && !Array.isArray(list) ? list.values() : list;
        for (const agent of iterable) {
          if (agent && agent.status === 'running') return true;
        }
      } catch (_error) {}
      return false;
    };

    const sendJson = (res, statusCode, body) => {
      res.statusCode = statusCode;
      res.setHeader('Content-Type', 'application/json; charset=utf-8');
      res.setHeader('Cache-Control', 'no-store');
      res.end(JSON.stringify(body));
    };

    const server = createServer((req, res) => {
      let url;
      try {
        url = new URL(req.url ?? '/', 'http://127.0.0.1');
      } catch (_error) {
        sendJson(res, 400, { error: 'bad-request' });
        return;
      }
      if (url.pathname !== statePath) {
        sendJson(res, 404, { error: 'not-found' });
        return;
      }
      if (req.method !== 'GET') {
        res.setHeader('Allow', 'GET');
        sendJson(res, 405, { error: 'method-not-allowed' });
        return;
      }
      sendJson(res, 200, { ...getBalanceState(), running: isAnyAgentRunning() });
    });

    server.on('error', (error) => {
      console.error('[whale-girl-hud] desktop pet state server failed:', error);
    });

    const startHelper = (stateUrl) => {
      const scriptPath = join(PACKAGE_DIR, 'desktop-pet.ps1');
      const imagePath = join(PACKAGE_DIR, 'assets', 'pet.png');
      let spawned;
      try {
        spawned = spawn('powershell.exe', [
          '-NoProfile',
          '-STA',
          '-ExecutionPolicy', 'Bypass',
          '-WindowStyle', 'Hidden',
          '-File', scriptPath,
          '-ImagePath', imagePath,
          '-StateUrl', stateUrl,
          '-ParentPid', String(process.pid),
        ], {
          windowsHide: true,
          stdio: 'ignore',
          detached: false,
        });
      } catch (error) {
        console.error('[whale-girl-hud] desktop pet could not start:', error);
        return;
      }
      child = spawned;
      spawned.on('error', (error) => {
        console.error('[whale-girl-hud] desktop pet process error:', error);
        if (child === spawned) child = null;
      });
      spawned.on('exit', () => {
        if (child === spawned) child = null;
      });
      spawned.unref();
    };

    server.listen(0, '127.0.0.1', () => {
      if (disposed) {
        try { server.close(); } catch (_error) {}
        return;
      }
      const address = server.address();
      if (!address || typeof address === 'string') return;
      const stateUrl = `http://127.0.0.1:${address.port}${statePath}`;
      if (process.env.WHALE_GIRL_HUD_DEBUG === '1') console.log('[whale-girl-hud] state URL', stateUrl);
      refresh();
      startHelper(stateUrl);
    });
    server.unref();

    return () => {
      disposed = true;
      try { server.close(); } catch (_error) {}
      try { server.closeAllConnections?.(); } catch (_error) {}
      const running = child;
      child = null;
      if (running && running.pid) {
        try {
          execFileSync('taskkill', ['/PID', String(running.pid), '/T', '/F'], {
            windowsHide: true,
            stdio: 'ignore',
          });
        } catch (_error) {}
      }
    };
  }, 'whale-girl-hud: desktop pet');
}
