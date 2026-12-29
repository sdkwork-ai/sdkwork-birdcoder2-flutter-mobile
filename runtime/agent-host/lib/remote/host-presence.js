// Presence socket for a device registered on the SDKWork app-api authority.
//
// `GET /app/v3/api/ai/devices` derives `online` from the realtime client
// instance store, not from the DSH Control WebSocket. A Host registered with
// an IAM session must keep `/app/v3/api/ai/devices/realtime/ws` authenticated
// so clients see it online and are allowed to connect. Memory only.
import { uuidV7 } from './protocol.js';

export const DEVICE_REALTIME_WS_PATH = '/app/v3/api/ai/devices/realtime/ws';

const MIN_HEARTBEAT_MS = 5_000;
const DEFAULT_HEARTBEAT_MS = 15_000;
const MAX_HEARTBEAT_MS = 60_000;
const HANDSHAKE_TIMEOUT_MS = 15_000;
const DEFAULT_RECONNECT_MIN_MS = 1_000;
const DEFAULT_RECONNECT_MAX_MS = 30_000;
const AUTH_RETRY_CODES = new Set(['AUTH_INVALID', 'TOKEN_EXPIRED', 'DEVICE_REVOKED', 'PEER_IDENTITY_MISMATCH']);

export function deviceRealtimeUrl(serverUrl) {
  const url = new URL(serverUrl);
  url.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:';
  url.pathname = `${url.pathname.replace(/\/$/, '')}${DEVICE_REALTIME_WS_PATH}`;
  return url.toString();
}

function safeCloseSocket(socket, code = 1000) {
  if (!socket) return;
  try {
    if (socket.readyState === 0 || socket.readyState === 1) socket.close(code);
  } catch { /* already gone */ }
}

function decodeFrame(data) {
  let text;
  if (typeof data === 'string') text = data;
  else if (data && typeof data.toString === 'function') text = data.toString('utf8');
  else return null;
  let value;
  try { value = JSON.parse(text); } catch { return null; }
  if (!value || typeof value !== 'object' || Array.isArray(value) || typeof value.type !== 'string') return null;
  const payload = value.payload && typeof value.payload === 'object' && !Array.isArray(value.payload)
    ? value.payload
    : value;
  return { type: value.type, payload };
}

export class HostPresence {
  #serverUrl;
  #deviceId;
  #accessToken;
  #enabled;
  #createSocket;
  #logger;
  #reconnectMinMs;
  #reconnectMaxMs;
  #instanceId = uuidV7();
  #stopped = true;
  #socket = null;
  #generation = 0;
  #heartbeat = null;
  #handshakeTimer = null;
  #reconnectTimer = null;
  #retryAttempt = 0;
  #authRetry = false;
  #pendingAuthRetry = false;
  #connecting = false;
  #authenticated = false;

  constructor({
    serverUrl, deviceId, accessToken, enabled, createSocket, logger,
    reconnectMinMs = DEFAULT_RECONNECT_MIN_MS, reconnectMaxMs = DEFAULT_RECONNECT_MAX_MS,
  }) {
    this.#serverUrl = serverUrl;
    this.#deviceId = deviceId;
    this.#accessToken = accessToken;
    this.#enabled = enabled;
    this.#createSocket = createSocket ?? (url => new WebSocket(url));
    this.#logger = logger;
    this.#reconnectMinMs = reconnectMinMs;
    this.#reconnectMaxMs = Math.max(reconnectMinMs, reconnectMaxMs);
  }

  apply() {
    if (!this.#enabled()) {
      this.stop();
      return;
    }
    if (!this.#stopped) return;
    this.#stopped = false;
    this.#retryAttempt = 0;
    this.#authRetry = false;
    void this.#connect(false);
  }

  restart() {
    this.stop();
    this.apply();
  }

  stop() {
    this.#stopped = true;
    this.#generation++;
    this.#connecting = false;
    this.#authenticated = false;
    this.#clearTimers();
    const socket = this.#socket;
    this.#socket = null;
    safeCloseSocket(socket);
  }

  #clearTimers() {
    if (this.#heartbeat) { clearInterval(this.#heartbeat); this.#heartbeat = null; }
    if (this.#handshakeTimer) { clearTimeout(this.#handshakeTimer); this.#handshakeTimer = null; }
    if (this.#reconnectTimer) { clearTimeout(this.#reconnectTimer); this.#reconnectTimer = null; }
  }

  async #connect(forceRefresh) {
    if (this.#stopped || this.#connecting) return;
    if (!this.#enabled()) { this.stop(); return; }
    const deviceId = this.#deviceId();
    if (typeof deviceId !== 'string' || !deviceId) return;
    this.#connecting = true;
    let accessToken;
    try {
      accessToken = await this.#accessToken(forceRefresh);
    } catch (err) {
      this.#connecting = false;
      if (this.#stopped) return;
      this.#logger?.debug?.(`host presence authentication unavailable: ${err?.code || 'UNKNOWN'}`);
      this.#scheduleReconnect();
      return;
    }
    this.#connecting = false;
    if (this.#stopped || !this.#enabled()) return;
    if (this.#deviceId() !== deviceId) { this.#scheduleReconnect(); return; }
    const generation = ++this.#generation;
    let socket;
    try {
      const serverUrl = typeof this.#serverUrl === 'function' ? this.#serverUrl() : this.#serverUrl;
      socket = this.#createSocket(deviceRealtimeUrl(serverUrl));
    } catch { this.#scheduleReconnect(); return; }
    this.#socket = socket;
    this.#handshakeTimer = setTimeout(() => {
      if (this.#generation !== generation || this.#socket !== socket) return;
      safeCloseSocket(socket, 1000);
    }, HANDSHAKE_TIMEOUT_MS);
    this.#handshakeTimer.unref?.();
    let opened = false;
    const open = () => {
      if (opened) return;
      opened = true;
      if (this.#generation !== generation || this.#socket !== socket || this.#stopped) return;
      try {
        socket.send(JSON.stringify({
          v: 1, type: 'auth.init', deviceId, accessToken, protocolVersion: 1,
          instanceId: this.#instanceId, surface: 'host',
        }));
      } catch { safeCloseSocket(socket, 1000); }
    };
    if (typeof socket.addEventListener === 'function') {
      socket.addEventListener('open', open);
      socket.addEventListener('message', event => this.#onMessage(socket, generation, event?.data));
      socket.addEventListener('error', () => {});
      socket.addEventListener('close', () => this.#onClose(socket, generation));
    } else {
      socket.onopen = open;
      socket.onmessage = event => this.#onMessage(socket, generation, event?.data);
      socket.onerror = () => {};
      socket.onclose = () => this.#onClose(socket, generation);
    }
  }

  #onMessage(socket, generation, data) {
    if (this.#generation !== generation || this.#socket !== socket) return;
    const frame = decodeFrame(data);
    if (!frame) return;
    if (frame.type === 'auth.ok') {
      this.#authenticated = true;
      this.#authRetry = false;
      this.#retryAttempt = 0;
      this.#startHeartbeat(socket, generation, frame.payload.heartbeatIntervalMs);
    } else if (frame.type === 'error') {
      if (typeof frame.payload.code === 'string' && AUTH_RETRY_CODES.has(frame.payload.code)) {
        this.#pendingAuthRetry = true;
      }
    }
  }

  #startHeartbeat(socket, generation, intervalMs) {
    if (this.#heartbeat) { clearInterval(this.#heartbeat); this.#heartbeat = null; }
    if (this.#handshakeTimer) { clearTimeout(this.#handshakeTimer); this.#handshakeTimer = null; }
    const interval = Number.isFinite(intervalMs)
      ? Math.min(MAX_HEARTBEAT_MS, Math.max(MIN_HEARTBEAT_MS, Math.floor(intervalMs)))
      : DEFAULT_HEARTBEAT_MS;
    const ping = () => {
      if (this.#generation !== generation || this.#socket !== socket || this.#stopped || !this.#authenticated) return;
      if (socket.readyState !== 1) return;
      try { socket.send(JSON.stringify({ v: 1, type: 'ping' })); } catch { /* close reconnects */ }
    };
    ping();
    this.#heartbeat = setInterval(ping, interval);
    this.#heartbeat.unref?.();
  }

  #onClose(socket, generation) {
    if (this.#generation !== generation || this.#socket !== socket) return;
    this.#socket = null;
    this.#authenticated = false;
    if (this.#heartbeat) { clearInterval(this.#heartbeat); this.#heartbeat = null; }
    if (this.#handshakeTimer) { clearTimeout(this.#handshakeTimer); this.#handshakeTimer = null; }
    if (this.#stopped) return;
    const retryAuth = this.#pendingAuthRetry && !this.#authRetry;
    this.#pendingAuthRetry = false;
    if (retryAuth) {
      this.#authRetry = true;
      void this.#connect(true);
    } else {
      this.#scheduleReconnect();
    }
  }

  #scheduleReconnect() {
    if (this.#stopped || this.#reconnectTimer) return;
    const exponent = Math.min(this.#retryAttempt, 5);
    const delay = Math.min(this.#reconnectMaxMs, this.#reconnectMinMs * 2 ** exponent);
    this.#retryAttempt += 1;
    this.#reconnectTimer = setTimeout(() => {
      this.#reconnectTimer = null;
      void this.#connect(false);
    }, delay);
    this.#reconnectTimer.unref?.();
  }
}
