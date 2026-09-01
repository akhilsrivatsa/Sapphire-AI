import {
  toGeminiSchema,
  toGroqJsonSchema,
  windowedNumberedContent,
} from "./llm.ts";

function makeFile(lineCount: number): string {
  return Array.from(
    { length: lineCount },
    (_, i) => `line ${i + 1} of a test file`,
  ).join("\n");
}

Deno.test("toGeminiSchema converts a plain type to Gemini's Type enum", () => {
  const converted = toGeminiSchema({ type: "string" });
  if (converted.type !== "STRING") {
    throw new Error(`Expected Gemini type STRING, got ${converted.type}`);
  }
  if (converted.nullable !== undefined) {
    throw new Error("A non-nullable field must not set nullable at all.");
  }
});

Deno.test("toGeminiSchema flattens a nullable union into type + nullable", () => {
  const converted = toGeminiSchema({ type: ["object", "null"] });
  if (converted.type !== "OBJECT") {
    throw new Error(`Expected base type OBJECT, got ${converted.type}`);
  }
  if (converted.nullable !== true) {
    throw new Error("A ['object', 'null'] type must set nullable: true.");
  }
});

Deno.test("toGeminiSchema marks every property required, nullable or not", () => {
  const converted = toGeminiSchema({
    type: "object",
    properties: {
      name: { type: ["string", "null"] },
      kind: { type: "string" },
    },
  });
  const required = converted.required as string[];
  if (!required.includes("name") || !required.includes("kind")) {
    throw new Error(
      "Every property must be required -- optionality is expressed via nullable, not omission.",
    );
  }
});

Deno.test("toGeminiSchema recurses into nested properties and array items", () => {
  const converted = toGeminiSchema({
    type: "object",
    properties: {
      items: {
        type: "array",
        items: { type: "object", properties: { line: { type: "integer" } } },
      },
    },
  });
  const properties = converted.properties as Record<string, unknown>;
  const items = properties.items as Record<string, unknown>;
  if (items.type !== "ARRAY") {
    throw new Error("Nested array type was not converted.");
  }
  const nestedItems = items.items as Record<string, unknown>;
  if (nestedItems.type !== "OBJECT") {
    throw new Error("Array item's own nested type was not converted.");
  }
});

Deno.test("toGroqJsonSchema keeps plain JSON Schema type strings as-is", () => {
  const converted = toGroqJsonSchema({ type: "string" });
  if (converted.type !== "string") {
    throw new Error(`Expected type "string", got ${converted.type}`);
  }
});

Deno.test("toGroqJsonSchema sets strict-mode required and additionalProperties", () => {
  const converted = toGroqJsonSchema({
    type: "object",
    properties: {
      name: { type: ["string", "null"] },
      kind: { type: "string" },
    },
  });
  const required = converted.required as string[];
  if (!required.includes("name") || !required.includes("kind")) {
    throw new Error("Every property must be listed in required (strict mode).");
  }
  if (converted.additionalProperties !== false) {
    throw new Error("Strict mode requires additionalProperties: false.");
  }
});

Deno.test("toGroqJsonSchema passes a nullable union through unchanged", () => {
  const converted = toGroqJsonSchema({ type: ["object", "null"] });
  const type = converted.type as string[];
  if (type[0] !== "object" || type[1] !== "null") {
    throw new Error(
      `Expected the type union to pass through as-is, got ${
        JSON.stringify(type)
      }`,
    );
  }
});

Deno.test("windowedNumberedContent returns the whole file unwindowed when it fits the budget", () => {
  const content = makeFile(5);
  const result = windowedNumberedContent(content, 2, 3, 10000);
  if (!result.startsWith("1: line 1")) {
    throw new Error(`Expected the file to start at line 1, got: ${result}`);
  }
  if (!result.includes("5: line 5")) {
    throw new Error("Expected the last line to still be present.");
  }
  if (result.includes("omitted")) {
    throw new Error("A file within budget must not be windowed at all.");
  }
});

Deno.test("windowedNumberedContent always keeps the full selection when windowing a large file", () => {
  const content = makeFile(2000);
  // Each numbered line is roughly 25-30 chars; a tiny budget forces
  // windowing while the selection itself (a handful of lines) still
  // fits easily.
  const result = windowedNumberedContent(content, 1000, 1005, 500);
  for (let line = 1000; line <= 1005; line++) {
    if (!result.includes(`${line}: line ${line} of a test file`)) {
      throw new Error(
        `Selected line ${line} must always be present in the window, even under a tight budget.`,
      );
    }
  }
});

Deno.test("windowedNumberedContent keeps real line numbers, not window-relative ones", () => {
  const content = makeFile(2000);
  const result = windowedNumberedContent(content, 1000, 1001, 500);
  // A window starting well after line 1 must not renumber from 1 -- the
  // whole point is that the model's line-number output stays trustworthy
  // against the real file.
  if (result.trim().startsWith("1: ")) {
    throw new Error(
      "A windowed selection deep in the file must not restart numbering at 1.",
    );
  }
});

Deno.test("windowedNumberedContent notes omitted line ranges at both ends when windowed", () => {
  const content = makeFile(2000);
  const result = windowedNumberedContent(content, 1000, 1001, 500);
  if (!result.includes("omitted")) {
    throw new Error("A windowed result must note that lines were omitted.");
  }
  if (!result.startsWith("… (lines 1-")) {
    throw new Error("Must note the omitted range at the start of the file.");
  }
  if (!result.trimEnd().match(/omitted\)$/)) {
    throw new Error("Must note the omitted range at the end of the file.");
  }
});

Deno.test("windowedNumberedContent handles a selection at the very start of the file", () => {
  const content = makeFile(2000);
  const result = windowedNumberedContent(content, 1, 2, 500);
  if (!result.startsWith("1: line 1")) {
    throw new Error(
      "A selection starting at line 1 must not omit anything before it.",
    );
  }
  if (result.includes("lines 1-")) {
    throw new Error("Nothing before line 1 exists to omit.");
  }
});

Deno.test("windowedNumberedContent handles a selection at the very end of the file", () => {
  const content = makeFile(2000);
  const result = windowedNumberedContent(content, 1999, 2000, 500);
  if (!result.trimEnd().endsWith("2000: line 2000 of a test file")) {
    throw new Error(
      "A selection ending at the last line must not omit anything after it.",
    );
  }
});
