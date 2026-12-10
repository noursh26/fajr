import type { Metadata } from "next";
import { IBM_Plex_Mono } from "next/font/google";
import "./globals.css";

const plexMono = IBM_Plex_Mono({
  variable: "--font-mono",
  subsets: ["latin"],
  weight: ["400", "500", "600"],
});

export const metadata: Metadata = {
  title: "رجال الفجر — على الفجر منلتقي",
  description:
    "منصّة رجال الفجر لمتابعة حضور صلاة الفجر برفقة وعادة — عمل 100% أوفلاين داخل المسجد مع إجماع لا مركزي وتوثيق ما بعد كمّي.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="ar" dir="rtl" className={`${plexMono.variable} h-full antialiased`}>
      <body className="min-h-full bg-[var(--paper)] text-[var(--night)] font-sans selection:bg-[var(--amber)]/40">
        {children}
      </body>
    </html>
  );
}
