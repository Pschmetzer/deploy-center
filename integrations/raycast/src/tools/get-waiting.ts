import { changed } from "../lib/deploys";
import { maskSecrets } from "../lib/log";
import { toolRow } from "../lib/text";

/** Lists the projects whose merged commits are not live yet: name, platform, commits waiting and the newest commit. Reads only. */
export default async function getWaiting() {
  const { data, warning } = await changed();
  return {
    waiting: data.map((p) => toolRow(p, maskSecrets)),
    ...(warning ? { incomplete: maskSecrets(warning) } : {}),
  };
}
