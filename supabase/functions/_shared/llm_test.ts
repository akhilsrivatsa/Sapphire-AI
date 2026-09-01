import { toGeminiSchema, toGroqJsonSchema } from "./llm.ts";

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
