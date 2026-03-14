import type { Metadata } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import { DownloadManagerProvider } from "@/components/download-manager";
import "./globals.css";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
});

export const metadata: Metadata = {
  title: "AzDome Attack — Fast Dashcam Transfer",
  description: "Bypass the slow AzDome app. Download dashcam videos at full WiFi 6 speed.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en" className="dark">
      <body
        className={`${geistSans.variable} ${geistMono.variable} antialiased bg-zinc-950 text-zinc-100`}
      >
        <DownloadManagerProvider>
          {children}
        </DownloadManagerProvider>
      </body>
    </html>
  );
}
