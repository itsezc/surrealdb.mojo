// Converts the CBOR test vectors of a surrealdb-protocol checkout
// (spec/vectors/cbor.yaml and cbor2.yaml) into one JSON file that
// tests/conformance/test_vectors.mojo reads, since Mojo has no YAML parser.
//
//   bun scripts/conformance_vectors.ts <surrealdb-protocol dir> <out.json>
//
// Each entry is { file, name, kind, formats, cbor, value }: `file` is
// "cbor" or "cbor2", `formats` is null or the dialects the vector holds
// for, and `value` is the vector's typed JSON, unchanged.

const [root, out] = process.argv.slice(2);
if (!root || !out) {
  console.error("usage: bun scripts/conformance_vectors.ts <surrealdb-protocol dir> <out.json>");
  process.exit(2);
}

const entries: unknown[] = [];
for (const file of ["cbor", "cbor2"]) {
  const text = await Bun.file(`${root}/spec/vectors/${file}.yaml`).text();
  const doc = Bun.YAML.parse(text) as { version: number; vectors: Record<string, unknown>[] };
  if (doc.version !== 1) {
    throw new Error(`${file}.yaml: unsupported version ${doc.version}`);
  }
  for (const v of doc.vectors) {
    // Hex that looks like a number would have been parsed as one.
    if (typeof v.cbor !== "string" || !/^([0-9a-f]{2})*$/.test(v.cbor)) {
      throw new Error(`${file}.yaml ${v.name}: cbor is not a hex string`);
    }
    entries.push({
      file,
      name: v.name,
      kind: v.kind,
      formats: v.formats ?? null,
      cbor: v.cbor,
      value: "value" in v ? v.value : null,
    });
  }
}
await Bun.write(out, JSON.stringify(entries, null, 1));
console.log(`wrote ${entries.length} vectors to ${out}`);
