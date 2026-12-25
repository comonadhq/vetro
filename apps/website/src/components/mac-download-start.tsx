"use client";

import { useEffect } from "react";

import { startsMacDownload } from "@/lib/mac-download";
import { site } from "@/lib/site";

export function MacDownloadStart() {
  useEffect(() => {
    if (startsMacDownload(window.navigator)) {
      window.location.assign(site.downloadPath);
    }
  }, []);

  return null;
}
