import { NextResponse } from "next/server";
import { NovatekClient } from "@/lib/dashcam";

const client = new NovatekClient();

export async function GET() {
  try {
    const [statusResult, batteryResult, storageResult, sdCardResult] =
      await Promise.allSettled([
        client.getStatus(),
        client.getBattery(),
        client.getStorageInfo(),
        client.getSDCardStatus(),
      ]);

    // If the basic status call failed, the dashcam is unreachable.
    if (statusResult.status === "rejected") {
      return NextResponse.json({ connected: false });
    }

    const response: {
      connected: boolean;
      battery?: number;
      storage?: { free: number; total: number; used: number };
      sdCardStatus?: string;
    } = { connected: true };

    if (batteryResult.status === "fulfilled") {
      response.battery = batteryResult.value;
    }

    if (storageResult.status === "fulfilled") {
      response.storage = storageResult.value;
    }

    if (sdCardResult.status === "fulfilled") {
      response.sdCardStatus = sdCardResult.value.value;
    }

    return NextResponse.json(response);
  } catch {
    return NextResponse.json({ connected: false });
  }
}
