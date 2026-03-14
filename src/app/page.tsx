"use client";

import { useCallback, useEffect, useState } from "react";
import { ConnectionStatus } from "@/components/connection-status";
import { StorageInfo } from "@/components/storage-info";
import { FileBrowser } from "@/components/file-browser";

export default function Home() {
  const [storage, setStorage] = useState<{
    free: number;
    total: number;
    used: number;
  } | null>(null);

  const fetchStorage = useCallback(async () => {
    try {
      const res = await fetch("/api/dashcam/status");
      if (!res.ok) return;
      const data = await res.json();
      if (data.storage) {
        setStorage(data.storage);
      }
    } catch {
      // storage fetch is best-effort
    }
  }, []);

  useEffect(() => {
    fetchStorage();
    const interval = setInterval(fetchStorage, 15000);
    return () => clearInterval(interval);
  }, [fetchStorage]);

  return (
    <div className="min-h-screen bg-zinc-950">
      <div className="mx-auto max-w-7xl px-4 py-6 sm:px-6 lg:px-8">
        {/* Header */}
        <div className="mb-6 flex items-center justify-between">
          <div>
            <h1 className="text-2xl font-bold tracking-tight text-zinc-100">
              AzDome Attack
            </h1>
            <p className="mt-1 text-sm text-zinc-500">
              Fast dashcam file transfer over WiFi
            </p>
          </div>
        </div>

        {/* Status bar */}
        <div className="mb-4 grid grid-cols-1 gap-4 lg:grid-cols-2">
          <ConnectionStatus />
          <StorageInfo storage={storage} />
        </div>

        {/* File browser */}
        <FileBrowser />
      </div>
    </div>
  );
}
