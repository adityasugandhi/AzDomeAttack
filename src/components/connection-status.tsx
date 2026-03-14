"use client";

import { useCallback, useEffect, useRef, useState } from "react";

interface DashcamStatus {
  connected: boolean;
  battery?: number;
  model?: string;
  firmware?: string;
  ssid?: string;
}

export function ConnectionStatus() {
  const [status, setStatus] = useState<DashcamStatus>({ connected: false });
  const [polling, setPolling] = useState(true);
  const heartbeatRef = useRef<ReturnType<typeof setInterval> | null>(null);

  const fetchStatus = useCallback(async () => {
    try {
      const res = await fetch("/api/dashcam/status");
      if (!res.ok) throw new Error("Status fetch failed");
      const data: DashcamStatus = await res.json();
      setStatus(data);
    } catch {
      setStatus({ connected: false });
    }
  }, []);

  const sendHeartbeat = useCallback(async () => {
    try {
      await fetch("/api/dashcam/heartbeat");
    } catch {
      // heartbeat failures are non-critical
    }
  }, []);

  // Poll status every 5 seconds
  useEffect(() => {
    if (!polling) return;
    fetchStatus();
    const interval = setInterval(fetchStatus, 5000);
    return () => clearInterval(interval);
  }, [polling, fetchStatus]);

  // Heartbeat every 10 seconds when connected
  useEffect(() => {
    if (status.connected) {
      sendHeartbeat();
      heartbeatRef.current = setInterval(sendHeartbeat, 10000);
    } else {
      if (heartbeatRef.current) {
        clearInterval(heartbeatRef.current);
        heartbeatRef.current = null;
      }
    }
    return () => {
      if (heartbeatRef.current) {
        clearInterval(heartbeatRef.current);
        heartbeatRef.current = null;
      }
    };
  }, [status.connected, sendHeartbeat]);

  const batteryColor =
    (status.battery ?? 0) > 50
      ? "text-emerald-400"
      : (status.battery ?? 0) > 20
        ? "text-yellow-400"
        : "text-red-400";

  return (
    <div className="flex items-center gap-4 rounded-xl border border-zinc-800 bg-zinc-900 px-4 py-3">
      {/* Connection indicator */}
      <div className="flex items-center gap-2">
        <span
          className={`inline-block h-2.5 w-2.5 rounded-full transition-colors duration-300 ${
            status.connected ? "bg-emerald-500 shadow-[0_0_6px_rgba(16,185,129,0.6)]" : "bg-red-500 shadow-[0_0_6px_rgba(239,68,68,0.6)]"
          }`}
        />
        <span
          className={`text-sm font-medium ${
            status.connected ? "text-emerald-400" : "text-red-400"
          }`}
        >
          {status.connected ? "Connected" : "Disconnected"}
        </span>
      </div>

      {status.connected && (
        <>
          {/* Separator */}
          <div className="h-4 w-px bg-zinc-700" />

          {/* Battery */}
          {status.battery != null && (
            <div className="flex items-center gap-1.5">
              <svg
                className={`h-4 w-4 ${batteryColor}`}
                fill="none"
                viewBox="0 0 24 24"
                strokeWidth={1.5}
                stroke="currentColor"
              >
                <path
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  d="M21 10.5h.375c.621 0 1.125.504 1.125 1.125v2.25c0 .621-.504 1.125-1.125 1.125H21M3.75 18h15A2.25 2.25 0 0021 15.75v-6a2.25 2.25 0 00-2.25-2.25h-15A2.25 2.25 0 001.5 9.75v6A2.25 2.25 0 003.75 18z"
                />
              </svg>
              <span className={`text-sm font-medium ${batteryColor}`}>
                {status.battery}%
              </span>
            </div>
          )}

          {/* Camera info */}
          {(status.model || status.ssid) && (
            <>
              <div className="h-4 w-px bg-zinc-700" />
              <div className="flex items-center gap-1.5">
                <svg
                  className="h-4 w-4 text-zinc-400"
                  fill="none"
                  viewBox="0 0 24 24"
                  strokeWidth={1.5}
                  stroke="currentColor"
                >
                  <path
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    d="M6.827 6.175A2.31 2.31 0 015.186 7.23c-.38.054-.757.112-1.134.175C2.999 7.58 2.25 8.507 2.25 9.574V18a2.25 2.25 0 002.25 2.25h15A2.25 2.25 0 0021.75 18V9.574c0-1.067-.75-1.994-1.802-2.169a47.865 47.865 0 00-1.134-.175 2.31 2.31 0 01-1.64-1.055l-.822-1.316a2.192 2.192 0 00-1.736-1.039 48.774 48.774 0 00-5.232 0 2.192 2.192 0 00-1.736 1.039l-.821 1.316z"
                  />
                  <path
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    d="M16.5 12.75a4.5 4.5 0 11-9 0 4.5 4.5 0 019 0z"
                  />
                </svg>
                <span className="text-sm text-zinc-300">
                  {status.model ?? status.ssid}
                </span>
                {status.firmware && (
                  <span className="text-xs text-zinc-500">
                    v{status.firmware}
                  </span>
                )}
              </div>
            </>
          )}
        </>
      )}

      {/* Manual refresh */}
      <button
        onClick={() => {
          setPolling(false);
          fetchStatus().then(() => setPolling(true));
        }}
        className="ml-auto rounded-lg p-1.5 text-zinc-400 transition-colors hover:bg-zinc-800 hover:text-zinc-200"
        title="Refresh status"
      >
        <svg
          className="h-4 w-4"
          fill="none"
          viewBox="0 0 24 24"
          strokeWidth={1.5}
          stroke="currentColor"
        >
          <path
            strokeLinecap="round"
            strokeLinejoin="round"
            d="M16.023 9.348h4.992v-.001M2.985 19.644v-4.992m0 0h4.992m-4.993 0l3.181 3.183a8.25 8.25 0 0013.803-3.7M4.031 9.865a8.25 8.25 0 0113.803-3.7l3.181 3.182"
          />
        </svg>
      </button>
    </div>
  );
}
