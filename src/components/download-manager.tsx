"use client";

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
  type ReactNode,
} from "react";

// ---- Types ----

export interface Download {
  id: string;
  fileName: string;
  path: string;
  progress: number;
  speed: number;
  downloaded: number;
  total: number;
  status: "queued" | "downloading" | "completed" | "error";
  error?: string;
}

export interface DownloadManagerContextType {
  downloads: Download[];
  addDownload: (file: { path: string; name: string; size: number }) => void;
  addDownloads: (files: { path: string; name: string; size: number }[]) => void;
  clearCompleted: () => void;
}

// ---- Context ----

const DownloadManagerContext = createContext<DownloadManagerContextType | null>(null);

export function useDownloadManager(): DownloadManagerContextType {
  const ctx = useContext(DownloadManagerContext);
  if (!ctx) throw new Error("useDownloadManager must be used within DownloadManagerProvider");
  return ctx;
}

// ---- Helpers ----

function formatBytes(bytes: number): string {
  if (bytes === 0) return "0 B";
  const units = ["B", "KB", "MB", "GB", "TB"];
  const i = Math.floor(Math.log(bytes) / Math.log(1024));
  const value = bytes / Math.pow(1024, i);
  return `${value.toFixed(i > 1 ? 1 : 0)} ${units[i]}`;
}

function formatSpeed(bytesPerSecond: number): string {
  return `${formatBytes(bytesPerSecond)}/s`;
}

const MAX_PARALLEL = 3;

// ---- Provider ----

export function DownloadManagerProvider({ children }: { children: ReactNode }) {
  const [downloads, setDownloads] = useState<Download[]>([]);
  const activeCountRef = useRef(0);
  const downloadsRef = useRef<Download[]>([]);

  // Keep ref in sync
  useEffect(() => {
    downloadsRef.current = downloads;
  }, [downloads]);

  const processQueue = useCallback(() => {
    const current = downloadsRef.current;
    const queued = current.filter((d) => d.status === "queued");
    const slotsAvailable = MAX_PARALLEL - activeCountRef.current;

    if (slotsAvailable <= 0 || queued.length === 0) return;

    const toStart = queued.slice(0, slotsAvailable);

    for (const dl of toStart) {
      activeCountRef.current++;

      // Mark as downloading
      setDownloads((prev) =>
        prev.map((d) => (d.id === dl.id ? { ...d, status: "downloading" as const } : d))
      );

      startDownload(dl.id, dl.path, dl.fileName, dl.total);
    }
  }, []);

  const startDownload = async (
    id: string,
    path: string,
    fileName: string,
    totalSize: number
  ) => {
    let lastTimestamp = Date.now();
    let lastBytes = 0;

    try {
      const res = await fetch(`/api/dashcam/download?path=${encodeURIComponent(path)}`);
      if (!res.ok) throw new Error(`HTTP ${res.status}`);

      const contentLength = res.headers.get("Content-Length");
      const total = contentLength ? parseInt(contentLength, 10) : totalSize;
      const reader = res.body?.getReader();
      if (!reader) throw new Error("No readable stream");

      const chunks: Uint8Array[] = [];
      let received = 0;

      while (true) {
        const { done, value } = await reader.read();
        if (done) break;

        chunks.push(value);
        received += value.length;

        const now = Date.now();
        const elapsed = (now - lastTimestamp) / 1000;
        const bytesInInterval = received - lastBytes;
        const speed = elapsed > 0 ? bytesInInterval / elapsed : 0;

        // Throttle state updates to ~4 per second
        if (elapsed >= 0.25) {
          lastTimestamp = now;
          lastBytes = received;

          const progress = total > 0 ? (received / total) * 100 : 0;
          setDownloads((prev) =>
            prev.map((d) =>
              d.id === id ? { ...d, downloaded: received, total, progress, speed } : d
            )
          );
        }
      }

      // Build blob and trigger browser download
      const blob = new Blob(chunks as BlobPart[]);
      const url = URL.createObjectURL(blob);
      const anchor = document.createElement("a");
      anchor.href = url;
      anchor.download = fileName;
      document.body.appendChild(anchor);
      anchor.click();
      document.body.removeChild(anchor);
      URL.revokeObjectURL(url);

      setDownloads((prev) =>
        prev.map((d) =>
          d.id === id
            ? { ...d, status: "completed" as const, progress: 100, downloaded: received, speed: 0 }
            : d
        )
      );
    } catch (err) {
      setDownloads((prev) =>
        prev.map((d) =>
          d.id === id
            ? {
                ...d,
                status: "error" as const,
                speed: 0,
                error: err instanceof Error ? err.message : "Unknown error",
              }
            : d
        )
      );
    } finally {
      activeCountRef.current--;
      // Check queue for next download
      setTimeout(() => processQueue(), 0);
    }
  };

  const addDownload = useCallback(
    (file: { path: string; name: string; size: number }) => {
      const dl: Download = {
        id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
        fileName: file.name,
        path: file.path,
        progress: 0,
        speed: 0,
        downloaded: 0,
        total: file.size,
        status: "queued",
      };
      setDownloads((prev) => [...prev, dl]);
      setTimeout(() => processQueue(), 0);
    },
    [processQueue]
  );

  const addDownloads = useCallback(
    (files: { path: string; name: string; size: number }[]) => {
      const newDownloads: Download[] = files.map((file, i) => ({
        id: `${Date.now()}-${i}-${Math.random().toString(36).slice(2, 8)}`,
        fileName: file.name,
        path: file.path,
        progress: 0,
        speed: 0,
        downloaded: 0,
        total: file.size,
        status: "queued" as const,
      }));
      setDownloads((prev) => [...prev, ...newDownloads]);
      setTimeout(() => processQueue(), 0);
    },
    [processQueue]
  );

  const clearCompleted = useCallback(() => {
    setDownloads((prev) => prev.filter((d) => d.status !== "completed" && d.status !== "error"));
  }, []);

  return (
    <DownloadManagerContext.Provider value={{ downloads, addDownload, addDownloads, clearCompleted }}>
      {children}
      <DownloadPanel />
    </DownloadManagerContext.Provider>
  );
}

// ---- Panel UI ----

function DownloadPanel() {
  const { downloads, clearCompleted } = useDownloadManager();
  const [collapsed, setCollapsed] = useState(false);

  if (downloads.length === 0) return null;

  const activeCount = downloads.filter(
    (d) => d.status === "downloading" || d.status === "queued"
  ).length;
  const completedCount = downloads.filter(
    (d) => d.status === "completed" || d.status === "error"
  ).length;

  return (
    <div className="fixed bottom-0 left-0 right-0 z-50 mx-auto max-w-2xl px-4 pb-4">
      <div className="overflow-hidden rounded-xl border border-zinc-800 bg-zinc-900 shadow-2xl shadow-black/50">
        {/* Header */}
        <button
          onClick={() => setCollapsed((c) => !c)}
          className="flex w-full items-center justify-between border-b border-zinc-800 px-4 py-3 text-left transition-colors hover:bg-zinc-800/50"
        >
          <div className="flex items-center gap-2">
            <svg
              className="h-4 w-4 text-emerald-400"
              fill="none"
              viewBox="0 0 24 24"
              strokeWidth={2}
              stroke="currentColor"
            >
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                d="M3 16.5v2.25A2.25 2.25 0 005.25 21h13.5A2.25 2.25 0 0021 18.75V16.5M16.5 12L12 16.5m0 0L7.5 12m4.5 4.5V3"
              />
            </svg>
            <span className="text-sm font-medium text-zinc-100">Downloads</span>
            {activeCount > 0 && (
              <span className="rounded-full bg-emerald-500/20 px-2 py-0.5 text-xs font-medium text-emerald-400">
                {activeCount} active
              </span>
            )}
          </div>
          <div className="flex items-center gap-2">
            {completedCount > 0 && (
              <button
                onClick={(e) => {
                  e.stopPropagation();
                  clearCompleted();
                }}
                className="rounded-lg px-2 py-1 text-xs text-zinc-400 transition-colors hover:bg-zinc-700 hover:text-zinc-200"
              >
                Clear completed
              </button>
            )}
            <svg
              className={`h-4 w-4 text-zinc-400 transition-transform duration-200 ${
                collapsed ? "rotate-180" : ""
              }`}
              fill="none"
              viewBox="0 0 24 24"
              strokeWidth={2}
              stroke="currentColor"
            >
              <path strokeLinecap="round" strokeLinejoin="round" d="M19.5 8.25l-7.5 7.5-7.5-7.5" />
            </svg>
          </div>
        </button>

        {/* Download list */}
        {!collapsed && (
          <div className="max-h-64 overflow-y-auto">
            {downloads.map((dl) => (
              <DownloadItem key={dl.id} download={dl} />
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

function DownloadItem({ download }: { download: Download }) {
  const statusIcon = {
    queued: (
      <div className="h-3 w-3 rounded-full border-2 border-zinc-600" />
    ),
    downloading: (
      <div className="h-3 w-3 animate-spin rounded-full border-2 border-emerald-400 border-t-transparent" />
    ),
    completed: (
      <svg className="h-3.5 w-3.5 text-emerald-400" fill="none" viewBox="0 0 24 24" strokeWidth={2.5} stroke="currentColor">
        <path strokeLinecap="round" strokeLinejoin="round" d="M4.5 12.75l6 6 9-13.5" />
      </svg>
    ),
    error: (
      <svg className="h-3.5 w-3.5 text-red-400" fill="none" viewBox="0 0 24 24" strokeWidth={2.5} stroke="currentColor">
        <path strokeLinecap="round" strokeLinejoin="round" d="M6 18L18 6M6 6l12 12" />
      </svg>
    ),
  };

  return (
    <div className="border-b border-zinc-800/50 px-4 py-3 last:border-b-0">
      <div className="mb-1.5 flex items-center gap-2">
        {statusIcon[download.status]}
        <span className="flex-1 truncate text-sm text-zinc-200">{download.fileName}</span>
        <span className="text-xs text-zinc-500">
          {download.status === "downloading" && formatSpeed(download.speed)}
          {download.status === "completed" && "Done"}
          {download.status === "queued" && "Queued"}
          {download.status === "error" && (
            <span className="text-red-400">{download.error ?? "Failed"}</span>
          )}
        </span>
      </div>

      {(download.status === "downloading" || download.status === "queued") && (
        <>
          <div className="mb-1 h-1 overflow-hidden rounded-full bg-zinc-800">
            <div
              className="h-full rounded-full bg-emerald-500 transition-all duration-300"
              style={{ width: `${download.progress}%` }}
            />
          </div>
          <div className="flex justify-between text-[10px] text-zinc-500">
            <span>
              {formatBytes(download.downloaded)} / {formatBytes(download.total)}
            </span>
            <span>{download.progress.toFixed(1)}%</span>
          </div>
        </>
      )}
    </div>
  );
}
