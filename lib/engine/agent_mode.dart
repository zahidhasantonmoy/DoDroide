/// Active agent capability mode.
///
/// Lives in its own library so [ToolRegistry] can derive per-mode tool
/// surfaces without importing the agent loop. Re-exported from
/// `agent_loop.dart`, so existing `import '.../agent_loop.dart';` call sites
/// continue to see `AgentMode` unchanged.
enum AgentMode { fast, planning, ask }
