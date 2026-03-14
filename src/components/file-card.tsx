"use client";

import { useState } from "react";

export interface DashcamFile {
  path: string;
  name: string;
  size: number;
  date: string;
  folder: string;
}

interface FileCardProps {
  file: DashcamFile;
  selected: boolean;
  onSelect: (path: string) => void;
  onDownload: (file: DashcamFile) => void;
}

function formatBytes(bytes: number): string {
  if (bytes === 0) return "0 B";
  const units = ["B", "KB", "MB", "GB", "TB"];
  const i = Math.floor(Math.log(bytes) / Math.log(1024));
  const value = bytes / Math.pow(1024, i);
  return `${value.toFixed(i > 1 ? 1 : 0)} ${units[i]}`;
}

function getCameraType(folder: string): { label: string; color: string } {
  const lower = folder.toLowerCase();
  // Match /F/ or /F at end for front camera, /R/ or /R at end for rear
  if (lower.includes("front") || lower.includes("fnt") || lower === "a" || /\/f(\/|$)/i.test(folder)) {
    return { label: "Front", color: "bg-blue-500/20 text-blue-400 border-blue-500/30" };
  }
  if (lower.includes("rear") || lower.includes("back") || lower === "b" || /\/r(\/|$)/i.test(folder)) {
    return { label: "Rear", color: "bg-amber-500/20 text-amber-400 border-amber-500/30" };
  }
  return { label: folder, color: "bg-zinc-500/20 text-zinc-400 border-zinc-500/30" };
}

export function FileCard({ file, selected, onSelect, onDownload }: FileCardProps) {
  const [imgError, setImgError] = useState(false);
  const camera = getCameraType(file.folder);

  return (
    <div
      className={`group relative overflow-hidden rounded-xl border transition-all duration-200 ${
        selected
          ? "border-emerald-500/50 bg-zinc-900 ring-1 ring-emerald-500/20"
          : "border-zinc-800 bg-zinc-900 hover:border-zinc-700"
      }`}
    >
      {/* Checkbox */}
      <button
        onClick={() => onSelect(file.path)}
        className="absolute left-3 top-3 z-10 flex h-5 w-5 items-center justify-center rounded border transition-all duration-150"
        aria-label={selected ? "Deselect file" : "Select file"}
      >
        <span
          className={`flex h-5 w-5 items-center justify-center rounded border transition-all duration-150 ${
            selected
              ? "border-emerald-500 bg-emerald-500"
              : "border-zinc-600 bg-zinc-800/80 backdrop-blur-sm group-hover:border-zinc-500"
          }`}
        >
          {selected && (
            <svg
              className="h-3 w-3 text-white"
              fill="none"
              viewBox="0 0 24 24"
              strokeWidth={3}
              stroke="currentColor"
            >
              <path strokeLinecap="round" strokeLinejoin="round" d="M4.5 12.75l6 6 9-13.5" />
            </svg>
          )}
        </span>
      </button>

      {/* Thumbnail */}
      <div className="relative aspect-video w-full overflow-hidden bg-zinc-800">
        {!imgError ? (
          <img
            src={`/api/dashcam/thumbnail?path=${encodeURIComponent(file.path)}`}
            alt={file.name}
            className="h-full w-full object-cover transition-transform duration-300 group-hover:scale-105"
            onError={() => setImgError(true)}
            loading="lazy"
          />
        ) : (
          <div className="flex h-full w-full items-center justify-center">
            <svg
              className="h-10 w-10 text-zinc-600"
              fill="none"
              viewBox="0 0 24 24"
              strokeWidth={1}
              stroke="currentColor"
            >
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                d="M3.375 19.5h17.25m-17.25 0a1.125 1.125 0 01-1.125-1.125M3.375 19.5h1.5C5.496 19.5 6 18.996 6 18.375m-2.625 0V5.625m0 12.75v-1.5c0-.621.504-1.125 1.125-1.125m18.375 2.625V5.625m0 12.75c0 .621-.504 1.125-1.125 1.125m1.125-1.125v-1.5c0-.621-.504-1.125-1.125-1.125m0 3.75h-1.5A1.125 1.125 0 0118 18.375M20.625 4.5H3.375m17.25 0c.621 0 1.125.504 1.125 1.125M20.625 4.5h-1.5C18.504 4.5 18 5.004 18 5.625m3.75 0v1.5c0 .621-.504 1.125-1.125 1.125M3.375 4.5c-.621 0-1.125.504-1.125 1.125M3.375 4.5h1.5C5.496 4.5 6 5.004 6 5.625m-3.75 0v1.5c0 .621.504 1.125 1.125 1.125m0 0h1.5m-1.5 0c-.621 0-1.125.504-1.125 1.125v1.5c0 .621.504 1.125 1.125 1.125m1.5-3.75C5.496 8.25 6 7.746 6 7.125v-1.5M4.875 8.25C5.496 8.25 6 8.754 6 9.375v1.5m0-5.25v5.25m0-5.25C6 5.004 6.504 4.5 7.125 4.5h9.75c.621 0 1.125.504 1.125 1.125m1.125 2.625h1.5m-1.5 0A1.125 1.125 0 0118 7.125v-1.5m1.125 2.625c-.621 0-1.125.504-1.125 1.125v1.5m2.625-2.625c.621 0 1.125.504 1.125 1.125v1.5c0 .621-.504 1.125-1.125 1.125M18 5.625v5.25M7.125 12h9.75m-9.75 0A1.125 1.125 0 016 10.875M7.125 12C6.504 12 6 12.504 6 13.125m0-2.25C6 11.496 5.496 12 4.875 12M18 10.875c0 .621-.504 1.125-1.125 1.125M18 10.875c0 .621.504 1.125 1.125 1.125m-2.25 0c.621 0 1.125.504 1.125 1.125m-12 5.25v-5.25m0 5.25c0 .621.504 1.125 1.125 1.125h9.75c.621 0 1.125-.504 1.125-1.125m-12 0v-1.5c0-.621-.504-1.125-1.125-1.125M18 18.375v-5.25m0 5.25v-1.5c0-.621.504-1.125 1.125-1.125M18 13.125v1.5c0 .621.504 1.125 1.125 1.125M18 13.125c0-.621.504-1.125 1.125-1.125M6 13.125v1.5c0 .621-.504 1.125-1.125 1.125M6 13.125C6 12.504 5.496 12 4.875 12m-1.5 0h1.5m-1.5 0c-.621 0-1.125.504-1.125 1.125v1.5c0 .621.504 1.125 1.125 1.125m1.5-3.75C5.496 12 6 12.504 6 13.125"
              />
            </svg>
          </div>
        )}

        {/* Camera badge overlay */}
        <span
          className={`absolute right-2 top-2 rounded-md border px-1.5 py-0.5 text-[10px] font-semibold uppercase ${camera.color}`}
        >
          {camera.label}
        </span>
      </div>

      {/* Info section */}
      <div className="p-3">
        <p className="mb-1 truncate text-sm font-medium text-zinc-100" title={file.name}>
          {file.name}
        </p>
        <div className="flex items-center gap-2 text-xs text-zinc-500">
          <span>{formatBytes(file.size)}</span>
          <span className="text-zinc-700">|</span>
          <span>{file.date}</span>
        </div>
      </div>

      {/* Download button */}
      <div className="border-t border-zinc-800 px-3 py-2">
        <button
          onClick={() => onDownload(file)}
          className="flex w-full items-center justify-center gap-1.5 rounded-lg bg-emerald-600/10 px-3 py-1.5 text-xs font-medium text-emerald-400 transition-colors hover:bg-emerald-600/20"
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
          Download
        </button>
      </div>
    </div>
  );
}
