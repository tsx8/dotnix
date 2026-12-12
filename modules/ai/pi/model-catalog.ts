import { readFile, rename, writeFile } from "node:fs/promises";
import { ModelRuntime } from "@earendil-works/pi-coding-agent";

export default async function () {
  const snapshot = process.env.DOTNIX_PI_MODEL_SNAPSHOT!;
  const extra = process.env.DOTNIX_PI_MODEL_EXTRA!;
  const result = process.env.DOTNIX_PI_MODEL_RESULT!;
  const previous: Record<string, Record<string, number>> = JSON.parse(await readFile(snapshot, "utf8"));
  const bindings = new Map(
    Object.entries(previous)
      .filter(([, models]) => Object.keys(models).length > 0)
      .map(([provider, models]) => [provider, new Set(Object.keys(models))]),
  );
  for (const ref of (await readFile(extra, "utf8")).split("\0").slice(0, -1)) {
    const separator = ref.indexOf("/");
    if (separator <= 0 || separator === ref.length - 1) {
      throw new Error(`Expected PROVIDER/ID, got ${JSON.stringify(ref)}.`);
    }
    const provider = ref.slice(0, separator);
    const ids = bindings.get(provider) ?? new Set<string>();
    ids.add(ref.slice(separator + 1));
    bindings.set(provider, ids);
  }

  const runtime = await ModelRuntime.create({
    modelsPath: null,
    allowModelNetwork: false,
    refreshOnCreate: false,
  });
  const windows = Object.fromEntries(
    [...bindings.keys()].sort().map((provider) => [
      provider,
      Object.fromEntries([...bindings.get(provider)!].sort().map((id) => {
        const ref = JSON.stringify(`${provider}/${id}`);
        const model = runtime.getModel(provider, id);
        if (!model || model.provider !== provider || model.id !== id) {
          throw new Error(`Locked Pi has no exact built-in model ${ref}.`);
        }
        const window = model.contextWindow;
        if (!Number.isSafeInteger(window) || window <= 0) {
          throw new Error(`Invalid built-in context window for ${ref}.`);
        }
        return [id, window];
      })),
    ]),
  );
  await writeFile(`${result}.tmp`, `${JSON.stringify(windows, null, 2)}\n`);
  await rename(`${result}.tmp`, result);
}
