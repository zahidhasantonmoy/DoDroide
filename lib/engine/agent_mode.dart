/// Active agent capability mode.
///
/// Lives in its own library so [ToolRegistry] can derive per-mode tool
/// surfaces without importing the agent loop. Re-exported from
/// `agent_loop.dart`, so existing `import '.../agent_loop.dart';` call sites
/// continue to see `AgentMode` unchanged.
///
/// `goal` is the 4th option in the mode dropdown (**Goal Mode / Autopilot**).
/// Inside a Worker session it exposes full tool access like `fast`.
enum AgentMode { fast, planning, ask, goal }
