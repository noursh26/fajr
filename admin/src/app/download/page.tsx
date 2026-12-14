import DownloadClient from "@/components/DownloadClient";

export const metadata = {
  title: "تحميل تطبيق رجال الفجر (Android Release APK)",
  description:
    "حمّل تطبيق رجال الفجر لأجهزة أندرويد وهواوي وجهّزه لتسجيل الحضور في المسجد دون إنترنت.",
};

export default function DownloadPage() {
  return <DownloadClient />;
}
