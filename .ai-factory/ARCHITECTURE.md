# Architecture: Structured Modules (Technical Layers)

## Folder Structure

```
Sources/Observe/
├── Public/    # init, log, startSpan/withSpan, inject/extract — the entire public surface
├── Context/   # @TaskLocal span context storage
├── Export/    # Background actor, URLSession OTLP/HTTP sender, bounded buffer
└── Model/     # LogRecord, Level, OTLP JSON encoding
```

## Dependency Rules

- `Public/` → all internal modules
- `Export/` → `Model/` only
- `Context/` → `Model/` only (SpanContext type)
- `Model/` → nothing internal
- ❌ nothing outside `Public/` exposes symbols to callers

## OTLP Wire Shape

Resource-level (set once per `init`): `project`, `service.name`, `service.instance.id`
Record-level: `severityText`, `body`, `timeUnixNano`, `trace_id` attribute

High-cardinality fields stay in record attributes — never promoted to resource level.
This shape is frozen cross-platform; changes here require coordinated changes in observe-js and observe-dart.
