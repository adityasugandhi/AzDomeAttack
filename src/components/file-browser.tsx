"use client";

import { useCallback, useEffect, useState } from "react";
import { FileCard, type DashcamFile } from "./file-card";
import { useDownloadManager } from "./download-manager";

type CameraFilter = "all" | "front" | "rear";

function isFrontCamera(folder: string): boolean {
  const lower = folder.toLowerCase();
  return lower.includes("front") || lower.includes("fnt") || lower === "a" || /\/f(\/|$)/i.test(folder);
}

function isRearCamera(folder: string): boolean {
  const lower = folder.toLowerCase();
  return lower.includes("rear") || lower.includes("back") || lower === "b" || /\/r(\/|$)/i.test(folder);
}

export function FileBrowser() {
  const [files, setFiles] = useState<DashcamFile[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [filter, setFilter] = useState<CameraFilter>("all");
  const { addDownload, addDownloads } = useDownloadManager();

  const fetchFiles = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await fetch("/api/dashcam/files");
      if (!res.ok) throw new Error(`Failed to fetch files (${res.status})`);
      const data = await res.json();
      setFiles(Array.isArray(data) ? data : data.files ?? []);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to load files");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    fetchFiles();
  }, [fetchFiles]);

  const filteredFiles = files.filter((file) => {
    if (filter === "front") return isFrontCamera(file.folder);
    if (filter === "rear") return isRearCamera(file.folder);
    return true;
  });

  const allSelected = filteredFiles.length > 0 && filteredFiles.every((f) => selected.has(f.path));

  const toggleSelect = (path: string) => {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(path)) {
        next.delete(path);
      } else {
        next.add(path);
      }
      return next;
    });
  };

  const toggleSelectAll = () => {
    if (allSelected) {
      setSelected(new Set());
    } else {
      setSelected(new Set(filteredFiles.map((f) => f.path)));
    }
  };

  const handleDownload = (file: DashcamFile) => {
    addDownload({ path: file.path, name: file.name, size: file.size });
  };

  const handleDownloadSelected = () => {
    const toDownload = filteredFiles.filter((f) => selected.has(f.path));
    addDownloads(toDownload.map((f) => ({ path: f.path, name: f.name, size: f.size })));
    setSelected(new Set());
  };

  const filterTabs: { key: CameraFilter; label: string }[] = [
    { key: "all", label: "All" },
    { key: "front", label: "Front" },
    { key: "rear", label: "Rear" },
  ];

  return (
    <div className="space-y-4">
      {/* Toolbar */}
      <div className="flex flex-wrap items-center gap-3 rounded-xl border border-zinc-800 bg-zinc-900 p-3">
        {/* Filter tabs */}
        <div className="flex rounded-lg bg-zinc-800 p-0.5">
          {filterTabs.map((tab) => (
            <button
              key={tab.key}
              onClick={() => setFilter(tab.key)}
              className={`rounded-md px-3 py-1.5 text-xs font-medium transition-all duration-150 ${
                filter === tab.key
                  ? "bg-zinc-700 text-zinc-100 shadow-sm"
                  : "text-zinc-400 hover:text-zinc-200"
              }`}
            >
              {tab.label}
            </button>
          ))}
        </div>

        <div className="flex-1" />

        {/* Select all */}
        <button
          onClick={toggleSelectAll}
          disabled={filteredFiles.length === 0}
          className="rounded-lg px-3 py-1.5 text-xs font-medium text-zinc-400 transition-colors hover:bg-zinc-800 hover:text-zinc-200 disabled:cursor-not-allowed disabled:opacity-40"
        >
          {allSelected ? "Deselect All" : "Select All"}
        </button>

        {/* Download selected */}
        {selected.size > 0 && (
          <button
            onClick={handleDownloadSelected}
            className="flex items-center gap-1.5 rounded-lg bg-emerald-600 px-3 py-1.5 text-xs font-medium text-white transition-colors hover:bg-emerald-500"
          >
            <svg
              className="h-3.5 w-3.5"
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
            Download ({selected.size})
          </button>
        )}

        {/* Refresh */}
        <button
          onClick={fetchFiles}
          disabled={loading}
          className="rounded-lg p-1.5 text-zinc-400 transition-colors hover:bg-zinc-800 hover:text-zinc-200 disabled:opacity-40"
          title="Refresh files"
        >
          <svg
            className={`h-4 w-4 ${loading ? "animate-spin" : ""}`}
            fill="none"
            viewBox="0 0 24 24"
            strokeWidth={2}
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

      {/* Error state */}
      {error && (
        <div className="rounded-xl border border-red-500/30 bg-red-500/10 px-4 py-3 text-sm text-red-400">
          {error}
        </div>
      )}

      {/* Loading skeleton */}
      {loading && (
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
          {Array.from({ length: 8 }).map((_, i) => (
            <div
              key={i}
              className="overflow-hidden rounded-xl border border-zinc-800 bg-zinc-900"
            >
              <div className="aspect-video w-full animate-pulse bg-zinc-800" />
              <div className="space-y-2 p-3">
                <div className="h-4 w-3/4 animate-pulse rounded bg-zinc-800" />
                <div className="h-3 w-1/2 animate-pulse rounded bg-zinc-800" />
              </div>
              <div className="border-t border-zinc-800 px-3 py-2">
                <div className="h-7 w-full animate-pulse rounded-lg bg-zinc-800" />
              </div>
            </div>
          ))}
        </div>
      )}

      {/* Empty state */}
      {!loading && !error && filteredFiles.length === 0 && (
        <div className="flex flex-col items-center justify-center rounded-xl border border-zinc-800 bg-zinc-900 py-16">
          <svg
            className="mb-3 h-12 w-12 text-zinc-700"
            fill="none"
            viewBox="0 0 24 24"
            strokeWidth={1}
            stroke="currentColor"
          >
            <path
              strokeLinecap="round"
              strokeLinejoin="round"
              d="M2.25 12.75V12A2.25 2.25 0 014.5 9.75h15A2.25 2.25 0 0121.75 12v.75m-8.69-6.44l-2.12-2.12a1.5 1.5 0 00-1.061-.44H4.5A2.25 2.25 0 002.25 6v12a2.25 2.25 0 002.25 2.25h15A2.25 2.25 0 0021.75 18V9a2.25 2.25 0 00-2.25-2.25h-5.379a1.5 1.5 0 01-1.06-.44z"
            />
          </svg>
          <p className="text-sm font-medium text-zinc-400">No files found</p>
          <p className="mt-1 text-xs text-zinc-600">
            {filter !== "all"
              ? `No ${filter} camera files. Try switching the filter.`
              : "Connect to your dashcam and refresh."}
          </p>
        </div>
      )}

      {/* File grid */}
      {!loading && filteredFiles.length > 0 && (
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
          {filteredFiles.map((file) => (
            <FileCard
              key={file.path}
              file={file}
              selected={selected.has(file.path)}
              onSelect={toggleSelect}
              onDownload={handleDownload}
            />
          ))}
        </div>
      )}
    </div>
  );
}
