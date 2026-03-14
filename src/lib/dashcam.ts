/**
 * Novatek protocol client for AzDome dashcams.
 *
 * The dashcam exposes an HTTP API at its base URL (default `http://192.168.1.254`)
 * when connected over WiFi. Commands are issued as query parameters and responses
 * are returned as XML. File browsing is done via an HTML directory listing.
 *
 * @module dashcam
 */

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

/** Represents a single file stored on the dashcam SD card. */
export interface DashcamFile {
  /** Full path on the device, e.g. `/DCIM/MOVIE/2024_0101_120000_001.MP4` */
  path: string;
  /** File name without leading directory, e.g. `2024_0101_120000_001.MP4` */
  name: string;
  /** File size in bytes. */
  size: number;
  /** Human-readable date string extracted from the file listing. */
  date: string;
  /** Parent folder path, e.g. `/DCIM/MOVIE` */
  folder: string;
}

/** High-level dashcam status snapshot. */
export interface DashcamStatus {
  connected: boolean;
  battery?: number;
  storage?: { free: number; total: number; used: number };
  sdCardStatus?: string;
}

/** Storage information returned by {@link NovatekClient.getStorageInfo}. */
export interface StorageInfo {
  free: number;
  total: number;
  used: number;
}

/** Raw camera status fields returned by cmd 3014. */
export interface CameraStatus {
  cmd: number;
  status: number;
  value: string;
}

/** SD card status result from cmd 3024. */
export interface SDCardStatus {
  cmd: number;
  status: number;
  value: string;
}

/** Configuration options accepted by {@link NovatekClient}. */
export interface NovatekClientOptions {
  /** Base URL of the dashcam HTTP server. Defaults to `http://192.168.1.254`. */
  baseUrl?: string;
  /** Timeout in milliseconds for command requests. Defaults to `5000`. */
  commandTimeout?: number;
}

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

const DEFAULT_BASE_URL = "http://192.168.1.254";
const DEFAULT_COMMAND_TIMEOUT = 5_000;

/** Well-known Novatek command codes used by AzDome dashcams. */
const CMD = {
  STATUS: 3014,
  FILE_LIST: 3015,
  HEARTBEAT: 3016,
  STORAGE_INFO: 3017,
  BATTERY: 3019,
  SD_CARD_STATUS: 3024,
  THUMBNAIL: 4001,
} as const;

// ---------------------------------------------------------------------------
// XML / HTML helpers (regex-based, no DOMParser dependency)
// ---------------------------------------------------------------------------

/**
 * Extract the text content of a single XML element by tag name.
 * Returns `undefined` when the tag is not found.
 */
function extractXmlTag(xml: string, tag: string): string | undefined {
  const re = new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, "i");
  const match = re.exec(xml);
  return match?.[1]?.trim();
}

/**
 * Extract all occurrences of a tag and return their text contents.
 */
function extractAllXmlTags(xml: string, tag: string): string[] {
  const re = new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, "gi");
  const results: string[] = [];
  let match: RegExpExecArray | null;
  while ((match = re.exec(xml)) !== null) {
    results.push(match[1].trim());
  }
  return results;
}

/**
 * Parse the Novatek XML envelope and return the three standard fields.
 */
function parseCommandResponse(xml: string): {
  cmd: number;
  status: number;
  value: string;
} {
  const cmd = Number(extractXmlTag(xml, "Cmd") ?? "0");
  const status = Number(extractXmlTag(xml, "Status") ?? "-1");
  const value = extractXmlTag(xml, "Value") ?? "";
  return { cmd, status, value };
}

/**
 * Parse the file-list XML returned by cmd 3015.
 *
 * The expected structure for each file entry is:
 * ```xml
 * <File>
 *   <NAME>A:\DCIM\MOVIE\2024_0101_120000_001.MP4</NAME>
 *   <FPATH>/DCIM/MOVIE/2024_0101_120000_001.MP4</FPATH>
 *   <SIZE>123456789</SIZE>
 *   <TIMECODE>2024/01/01 12:00:00</TIMECODE>
 *   <TIME>2024/01/01 12:00:00</TIME>
 *   <ATTR>32</ATTR>
 * </File>
 * ```
 *
 * Some firmwares use `FPATH`, others embed the path inside `NAME` with a
 * drive-letter prefix (`A:\`). We handle both.
 */
function parseFileListXml(xml: string): DashcamFile[] {
  const fileBlocks = extractAllXmlTags(xml, "File");
  return fileBlocks.map((block) => {
    const rawName = extractXmlTag(block, "NAME") ?? "";
    const fpath = extractXmlTag(block, "FPATH");
    const sizeStr = extractXmlTag(block, "SIZE") ?? "0";
    const date =
      extractXmlTag(block, "TIMECODE") ??
      extractXmlTag(block, "TIME") ??
      "";

    // Normalise the path: strip drive-letter prefix (A:\ or A:/) and back-slashes.
    let path = (fpath ?? rawName)
      .replace(/^[A-Z]:[/\\]/i, "/")
      .replace(/\\/g, "/");
    if (!path.startsWith("/")) {
      path = `/${path}`;
    }

    const name = path.split("/").pop() ?? path;
    const folder = path.substring(0, path.lastIndexOf("/")) || "/";

    return {
      path,
      name,
      size: Number(sizeStr),
      date,
      folder,
    };
  });
}

/**
 * Fallback parser: scrape the HTML directory listing served at the base URL.
 *
 * Typical HTML contains anchor tags like:
 * ```html
 * <a href="/DCIM/MOVIE/2024_0101_120000_001.MP4">2024_0101_120000_001.MP4</a>  123456789  2024/01/01 12:00:00
 * ```
 */
function parseDirectoryListingHtml(html: string): DashcamFile[] {
  const files: DashcamFile[] = [];

  // Match anchor tags with href and optional trailing size/date text.
  const anchorRe =
    /<a\s+href="([^"]+)"[^>]*>([^<]+)<\/a>\s*([\d,]+)?\s*([\d/]+\s+[\d:]+)?/gi;

  let match: RegExpExecArray | null;
  while ((match = anchorRe.exec(html)) !== null) {
    const href = match[1];
    const linkText = match[2].trim();
    const rawSize = (match[3] ?? "0").replace(/,/g, "");
    const date = match[4]?.trim() ?? "";

    // Skip parent-directory links and non-file entries.
    if (href === "../" || href === "/" || linkText === "..") continue;

    let path = href;
    if (!path.startsWith("/")) {
      path = `/${path}`;
    }

    const name = path.split("/").pop() ?? linkText;
    const folder = path.substring(0, path.lastIndexOf("/")) || "/";

    files.push({
      path,
      name,
      size: Number(rawSize),
      date,
      folder,
    });
  }

  return files;
}

// ---------------------------------------------------------------------------
// NovatekClient
// ---------------------------------------------------------------------------

/**
 * HTTP client for communicating with AzDome dashcams over the Novatek protocol.
 *
 * @example
 * ```ts
 * import { NovatekClient } from "@/lib/dashcam";
 *
 * const cam = new NovatekClient();
 * const files = await cam.getFileList();
 * console.log(files);
 * ```
 */
export class NovatekClient {
  private readonly baseUrl: string;
  private readonly commandTimeout: number;

  constructor(options?: NovatekClientOptions) {
    const raw = options?.baseUrl ?? DEFAULT_BASE_URL;
    // Strip trailing slash so we can safely append paths later.
    this.baseUrl = raw.replace(/\/+$/, "");
    this.commandTimeout = options?.commandTimeout ?? DEFAULT_COMMAND_TIMEOUT;
  }

  // -----------------------------------------------------------------------
  // Private helpers
  // -----------------------------------------------------------------------

  /**
   * Send a command to the dashcam and return the raw XML response body.
   * Uses an `AbortController` to enforce the configured timeout.
   */
  private async sendCommand(
    cmd: number,
    extraParams?: Record<string, string>,
  ): Promise<string> {
    const url = new URL(this.baseUrl);
    url.searchParams.set("custom", "1");
    url.searchParams.set("cmd", String(cmd));

    if (extraParams) {
      for (const [key, value] of Object.entries(extraParams)) {
        url.searchParams.set(key, value);
      }
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.commandTimeout);

    try {
      const response = await fetch(url.toString(), {
        signal: controller.signal,
      });

      if (!response.ok) {
        throw new Error(
          `Dashcam command ${cmd} failed with HTTP ${response.status}`,
        );
      }

      return await response.text();
    } finally {
      clearTimeout(timer);
    }
  }

  /**
   * Send a command and parse the standard XML envelope.
   * Throws if the dashcam reports a non-zero status.
   */
  private async command(
    cmd: number,
    extraParams?: Record<string, string>,
  ): Promise<{ cmd: number; status: number; value: string }> {
    const xml = await this.sendCommand(cmd, extraParams);
    const parsed = parseCommandResponse(xml);

    if (parsed.status !== 0) {
      throw new Error(
        `Dashcam command ${cmd} returned error status ${parsed.status}`,
      );
    }

    return parsed;
  }

  // -----------------------------------------------------------------------
  // Public API
  // -----------------------------------------------------------------------

  /**
   * Retrieve the camera status (cmd 3014).
   *
   * The exact fields inside `Value` depend on firmware; the raw parsed
   * envelope is returned so callers can inspect it.
   */
  async getStatus(): Promise<CameraStatus> {
    return this.command(CMD.STATUS);
  }

  /**
   * Retrieve the list of files on the dashcam (cmd 3015).
   *
   * Falls back to scraping the HTML directory listing served at the base
   * URL when the XML response contains no `<File>` blocks.
   */
  async getFileList(): Promise<DashcamFile[]> {
    const xml = await this.sendCommand(CMD.FILE_LIST);
    const files = parseFileListXml(xml);

    if (files.length > 0) {
      return files;
    }

    // Fallback: HTML directory listing.
    return this.getFileListFromHtml();
  }

  /**
   * Scrape the HTML directory listing at the dashcam root URL.
   * Useful as a fallback or when cmd 3015 is not supported.
   */
  async getFileListFromHtml(): Promise<DashcamFile[]> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.commandTimeout);

    try {
      const response = await fetch(this.baseUrl, {
        signal: controller.signal,
      });

      if (!response.ok) {
        throw new Error(
          `Failed to fetch directory listing: HTTP ${response.status}`,
        );
      }

      const html = await response.text();
      return parseDirectoryListingHtml(html);
    } finally {
      clearTimeout(timer);
    }
  }

  /**
   * Retrieve SD card storage information (cmd 3017).
   *
   * The `Value` field typically contains `free/total` in KB.
   */
  async getStorageInfo(): Promise<StorageInfo> {
    const xml = await this.sendCommand(CMD.STORAGE_INFO);
    const parsed = parseCommandResponse(xml);

    // Try to extract structured fields first.
    const freeStr = extractXmlTag(xml, "Free") ?? extractXmlTag(xml, "free");
    const totalStr =
      extractXmlTag(xml, "Total") ?? extractXmlTag(xml, "total");

    let free: number;
    let total: number;

    if (freeStr != null && totalStr != null) {
      free = Number(freeStr);
      total = Number(totalStr);
    } else {
      // Fallback: parse "free/total" from the Value field.
      const parts = parsed.value.split("/").map((s) => Number(s.trim()));
      free = parts[0] ?? 0;
      total = parts[1] ?? 0;
    }

    return {
      free,
      total,
      used: total - free,
    };
  }

  /**
   * Retrieve the battery level (cmd 3019).
   *
   * Returns the battery level as a number. The exact range depends on
   * firmware (commonly 0-100 or 0-3).
   */
  async getBattery(): Promise<number> {
    const { value } = await this.command(CMD.BATTERY);
    return Number(value);
  }

  /**
   * Send a heartbeat to keep the WiFi connection alive (cmd 3016).
   *
   * Should be called periodically (e.g. every 5-10 seconds) while the
   * app maintains a connection to the dashcam.
   */
  async heartbeat(): Promise<void> {
    await this.command(CMD.HEARTBEAT);
  }

  /**
   * Build the URL for a file thumbnail (cmd 4001).
   *
   * This does **not** make a network request; it returns the URL that can
   * be used in an `<img>` tag or passed to `fetch`.
   *
   * @param path - The file path on the dashcam, e.g. `/DCIM/MOVIE/file.MP4`
   */
  getThumbnailUrl(path: string): string {
    const url = new URL(this.baseUrl);
    url.searchParams.set("custom", "1");
    url.searchParams.set("cmd", String(CMD.THUMBNAIL));
    url.searchParams.set("str", path);
    return url.toString();
  }

  /**
   * Build the direct download URL for a file on the dashcam.
   *
   * This does **not** make a network request; it returns the URL that can
   * be used to stream or save the file.
   *
   * @param path - The file path on the dashcam, e.g. `/DCIM/MOVIE/file.MP4`
   */
  downloadFileUrl(path: string): string {
    const normalized = path.startsWith("/") ? path : `/${path}`;
    return `${this.baseUrl}${normalized}`;
  }

  /**
   * Retrieve the SD card status (cmd 3024).
   */
  async getSDCardStatus(): Promise<SDCardStatus> {
    return this.command(CMD.SD_CARD_STATUS);
  }

  /**
   * Convenience method that gathers status, battery, storage and SD card
   * info into a single {@link DashcamStatus} object.
   *
   * Individual sub-requests that fail are silently ignored so that partial
   * information is still returned.
   */
  async getFullStatus(): Promise<DashcamStatus> {
    const result: DashcamStatus = { connected: false };

    try {
      await this.getStatus();
      result.connected = true;
    } catch {
      return result;
    }

    const [batteryResult, storageResult, sdResult] = await Promise.allSettled([
      this.getBattery(),
      this.getStorageInfo(),
      this.getSDCardStatus(),
    ]);

    if (batteryResult.status === "fulfilled") {
      result.battery = batteryResult.value;
    }

    if (storageResult.status === "fulfilled") {
      result.storage = storageResult.value;
    }

    if (sdResult.status === "fulfilled") {
      result.sdCardStatus = sdResult.value.value;
    }

    return result;
  }
}

// Default export for convenience; named export also available above.
export default NovatekClient;
