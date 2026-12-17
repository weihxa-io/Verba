// 与 Swift 侧 WorkflowGraph 对齐的数据模型（P0 最小子集）

export type NodeType =
  | "start"
  | "llm"
  | "agent"
  | "tool"
  | "knowledge"
  | "transform"
  | "aggregator"
  | "ifElse"
  | "approval"
  | "end";

export type NodeStatus =
  | "pending"
  | "running"
  | "done"
  | "failed"
  | "skipped";

export interface XY {
  x: number;
  y: number;
}

export interface GraphNode {
  id: string;
  type: NodeType;
  title: string;
  position: XY;
  iterates?: boolean;
}

export interface GraphEdge {
  id: string;
  source: string;
  target: string;
  sourceHandle?: string | null;
  targetHandle?: string | null;
  branch?: string | null;
}

export interface WorkflowDef {
  version: number;
  id: string;
  name: string;
  description: string;
  nodes: GraphNode[];
  edges: GraphEdge[];
  inputs?: string[];
  readonly?: boolean;
}

// Swift → 画布 的消息
export type HostMessage =
  | { type: "load.graph"; payload: WorkflowDef }
  | { type: "load.strings"; payload: Record<string, string> }
  | { type: "load.theme"; payload: { dark: boolean } }
  | { type: "run.status"; payload: { nodeId: string; status: NodeStatus } }
  | { type: "run.reset"; payload: Record<string, never> }
  | { type: "run.done"; payload: { ok: boolean } }
  | { type: "select.node"; payload: { nodeId: string } }
  | { type: "node.update"; payload: { nodeId: string; title?: string; type?: NodeType } }
  | { type: "node.add"; payload: { id: string; type: NodeType; title: string; position: XY } }
  | { type: "node.badge"; payload: { nodeId: string; level: string; message: string } }
  | { type: "set.readonly"; payload: { readonly: boolean } }
  | { type: "clear"; payload: Record<string, never> }
  | { type: "focus.node"; payload: { nodeId: string } };
