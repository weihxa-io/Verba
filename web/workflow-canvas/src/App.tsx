import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ReactFlow,
  Background,
  Controls,
  applyNodeChanges,
  applyEdgeChanges,
  addEdge,
  Handle,
  Position,
  type Node,
  type Edge,
  type NodeChange,
  type EdgeChange,
  type Connection,
  type NodeProps
} from "@xyflow/react";
import { bridge, onHostMessage, notifyReady } from "./bridge";
import type { HostMessage, NodeStatus, NodeType, WorkflowDef } from "./types";

const NODE_W = 200;

// 节点图标（用简单字符占位，P1 再美化）
const KIND_ICON: Record<NodeType, string> = {
  start: "▶",
  llm: "✦",
  agent: "☺",
  tool: "🔧",
  transform: "⇄",
  ifElse: "⑂",
  end: "⏹"
};

const STATUS_COLOR: Record<NodeStatus, string> = {
  pending: "#9aa0a6",
  running: "#2f7bf6",
  done: "#28a745",
  failed: "#dc3545",
  skipped: "#b0b0b0"
};

type VerbaData = {
  title: string;
  kind: NodeType;
  status: NodeStatus;
};

function VerbaNode({ data, selected }: NodeProps<Node<VerbaData>>) {
  const d = data as VerbaData;
  const color = STATUS_COLOR[d.status] ?? STATUS_COLOR.pending;
  return (
    <div
      className={"verba-node" + (selected ? " selected" : "")}
      style={{ width: NODE_W, borderColor: color }}
    >
      <Handle type="target" position={Position.Top} />
      <div className="verba-node-head">
        <span className="verba-node-icon">{KIND_ICON[d.kind] ?? "•"}</span>
        <span className="verba-node-title">{d.title || d.kind}</span>
      </div>
      <div className="verba-node-sub" style={{ color }}>
        {d.kind}
      </div>
      <Handle type="source" position={Position.Bottom} />
    </div>
  );
}

function defToFlow(def: WorkflowDef): { nodes: Node<VerbaData>[]; edges: Edge[] } {
  const nodes: Node<VerbaData>[] = (def.nodes ?? []).map((n) => ({
    id: n.id,
    type: "verba",
    position: n.position ?? { x: 0, y: 0 },
    data: { title: n.title, kind: n.type, status: "pending" }
  }));
  const edges: Edge[] = (def.edges ?? []).map((e) => ({
    id: e.id,
    source: e.source,
    target: e.target,
    sourceHandle: e.sourceHandle ?? undefined,
    targetHandle: e.targetHandle ?? undefined,
    label: e.branch ?? undefined,
    animated: false
  }));
  return { nodes, edges };
}

function flowToDef(
  meta: { version: number; id: string; name: string; description: string },
  nodes: Node<VerbaData>[],
  edges: Edge[]
): WorkflowDef {
  return {
    version: meta.version || 1,
    id: meta.id,
    name: meta.name,
    description: meta.description,
    nodes: nodes.map((n) => ({
      id: n.id,
      type: (n.data?.kind ?? "llm") as NodeType,
      title: n.data?.title ?? "",
      position: { x: Math.round(n.position.x), y: Math.round(n.position.y) }
    })),
    edges: edges.map((e) => ({
      id: e.id,
      source: e.source,
      target: e.target,
      sourceHandle: e.sourceHandle ?? null,
      targetHandle: e.targetHandle ?? null,
      branch: (e.label as string) ?? null
    }))
  };
}

export default function App() {
  const [nodes, setNodes] = useState<Node<VerbaData>[]>([]);
  const [edges, setEdges] = useState<Edge[]>([]);
  const metaRef = useRef({ version: 1, id: "", name: "", description: "" });
  const suppressEmit = useRef(false);

  const nodeTypes = useMemo(() => ({ verba: VerbaNode }), []);

  const emitGraph = useCallback(
    (ns: Node<VerbaData>[], es: Edge[]) => {
      if (suppressEmit.current) return;
      bridge.emit("graph.changed", flowToDef(metaRef.current, ns, es));
    },
    []
  );

  const onNodesChange = useCallback(
    (changes: NodeChange<Node<VerbaData>>[]) => {
      setNodes((ns) => {
        const next = applyNodeChanges(changes, ns);
        emitGraph(next, edges);
        return next;
      });
    },
    [edges, emitGraph]
  );

  const onEdgesChange = useCallback(
    (changes: EdgeChange<Edge>[]) => {
      setEdges((es) => {
        const next = applyEdgeChanges(changes, es);
        emitGraph(nodes, next);
        return next;
      });
    },
    [nodes, emitGraph]
  );

  const onConnect = useCallback(
    (conn: Connection) => {
      setEdges((es) => {
        const next = addEdge({ ...conn, id: `e-${conn.source}-${conn.target}-${Date.now()}` }, es);
        emitGraph(nodes, next);
        return next;
      });
    },
    [nodes, emitGraph]
  );

  const onNodeClick = useCallback((_: unknown, node: Node<VerbaData>) => {
    bridge.emit("node.selected", { nodeId: node.id });
  }, []);

  // 处理宿主消息
  useEffect(() => {
    const handle = (msg: HostMessage) => {
      switch (msg.type) {
        case "load.graph": {
          const def = msg.payload as WorkflowDef;
          metaRef.current = {
            version: def.version ?? 1,
            id: def.id ?? "",
            name: def.name ?? "",
            description: def.description ?? ""
          };
          suppressEmit.current = true;
          const { nodes: n, edges: e } = defToFlow(def);
          setNodes(n);
          setEdges(e);
          suppressEmit.current = false;
          break;
        }
        case "run.reset":
          setNodes((ns) => ns.map((n) => ({ ...n, data: { ...n.data, status: "pending" } })));
          setEdges((es) => es.map((e) => ({ ...e, animated: false })));
          break;
        case "run.status": {
          const { nodeId, status } = msg.payload;
          setNodes((ns) =>
            ns.map((n) => (n.id === nodeId ? { ...n, data: { ...n.data, status } } : n))
          );
          break;
        }
        case "run.done":
          setEdges((es) => es.map((e) => ({ ...e, animated: false })));
          break;
        case "select.node": {
          const { nodeId } = msg.payload;
          setNodes((ns) => ns.map((n) => ({ ...n, selected: n.id === nodeId })));
          break;
        }
        case "load.theme":
        case "load.strings":
        default:
          break;
      }
    };
    onHostMessage(handle);
    notifyReady();
  }, []);

  return (
    <div style={{ width: "100vw", height: "100vh" }}>
      <ReactFlow
        nodes={nodes}
        edges={edges}
        nodeTypes={nodeTypes}
        onNodesChange={onNodesChange}
        onEdgesChange={onEdgesChange}
        onConnect={onConnect}
        onNodeClick={onNodeClick}
        fitView
        proOptions={{ hideAttribution: true }}
      >
        <Background />
        <Controls />
      </ReactFlow>
    </div>
  );
}
