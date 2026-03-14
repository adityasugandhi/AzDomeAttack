import { NextResponse } from "next/server";
import { NovatekClient } from "@/lib/dashcam";

const client = new NovatekClient();

export async function GET() {
  try {
    await client.heartbeat();
    return NextResponse.json({ alive: true });
  } catch {
    return NextResponse.json({ alive: false });
  }
}
