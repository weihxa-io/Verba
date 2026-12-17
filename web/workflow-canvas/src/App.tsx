import { useCallback, useEffect, useMemo, useRef, useState, type DragEvent } from "react";
import {
  ReactFlow,
  ReactFlowProvider,
  Background,
  Controls,
  MiniMap,
  BaseEdge,
  EdgeLabelRenderer,
  getBezierPath,
  MarkerType,
  applyNodeChanges,
  applyEdgeChanges,
  addEdge,
  useReactFlow,
  Handle,
  Position,
  type Node,
  type Edge,
  type EdgeProps,
  type NodeChange,
  type EdgeChange,
  type Connection,
  type NodeProps
} from "@xyflow/react";
import { bridge, onHostMessage, notifyReady } from "./bridge";
import type { HostMessage, NodeStatus, NodeType, WorkflowDef } from "./types";

const NODE_W = 200;

const KIND_ICON: Record<NodeType, string> = {
  start: "▶",
  llm: "✦",
  agent: "☺",
  tool: "🔧",
  knowledge: "📚",
  transform: "⇄",
  aggregator: "⧉",
  ifElse: "⑂",
  approval: "✋",
  end: "⏹"
};

const KIND_LABEL: Record<NodeType, string> = {
  start: "开始",
  llm: "模型",
  agent: "智能体",
  tool: "工具",
  knowledge: "知识库",
  transform: "转换",
  aggregator: "聚合",
  ifElse: "条件",
  approval: "人工确认",
  end: "结束"
};

// 可在画布上新增的节点类型（不含 start/end，二者唯一、由模板内置）
const PALETTE: NodeType[] = ["llm", "agent", "tool", "knowledge", "transform", "aggregator", "ifElse", "approval"];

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
  inputs?: string[];
  badge?: { level: string; message: string };
  iterates?: boolean;
};

function makeVerbaNode(labels: Record<string, string>) {
  return function VerbaNode({ data, selected }: NodeProps<Node<VerbaData>>) {
    const d = data as VerbaData;
    const color = STATUS_COLOR[d.status] ?? STATUS_COLOR.pending;
    return (
      <div className={"verba-node" + (selected ? " selected" : "")} style={{ width: NODE_W, borderColor: color }}>
        <Handle type="target" position={Position.Top} />
        {d.badge ? (
          <span className={"verba-badge " + d.badge.level} title={d.badge.message}>
            {d.badge.level === "error" ? "!" : "•"}
          </span>
        ) : null}
        <div className="verba-node-head">
          <span className="verba-node-icon">{KIND_ICON[d.kind] ?? "•"}</span>
          <span className="verba-node-title">{d.title || labels[`node.${d.kind}`] || KIND_LABEL[d.kind] || d.kind}</span>
        </div>
        <div className="verba-node-sub" style={{ color }}>{labels[`node.${d.kind}`] || d.kind}</div>
        {d.kind === "start" && d.inputs && d.inputs.length > 0 ? (
          <div className="verba-node-inputs">{labels["inputs.prefix"] ?? "输入"}：{d.inputs.join(", ")}</div>
        ) : null}
        {d.iterates ? (
          <div className="verba-node-subflow">⊞ {labels["node.subflow"] ?? "子流程"}</div>
        ) : null}
        {d.kind === "ifElse" ? (
          <>
            <Handle type="source" id="true" position={Position.Bottom} style={{ left: "30%" }} />
            <Handle type="source" id="false" position={Position.Bottom} style={{ left: "70%" }} />
            <div className="verba-branch-labels">
              <span>{labels["branch.yes"] ?? "是"}</span>
              <span>{labels["branch.no"] ?? "否"}</span>
            </div>
          </>
        ) : (
          <Handle type="source" position={Position.Bottom} />
        )}
      </div>
    );
  };
}

// 可删除的边：悬停/选中时在中点显示 × 按钮
function makeDeletableEdge(labels: Record<string, string>) {
  return function DeletableEdge(props: EdgeProps) {
    const { id, sourceX, sourceY, targetX, targetY, sourcePosition, targetPosition, markerEnd, style, label, selected } = props;
    const [path, labelX, labelY] = getBezierPath({
      sourceX, sourceY, targetX, targetY, sourcePosition, targetPosition
    });
    const { deleteElements } = useReactFlow();
    const [hover, setHover] = useState(false);
    return (
      <>
        <BaseEdge id={id} path={path} markerEnd={markerEnd as string} style={style} />
        {label ? (
          <EdgeLabelRenderer>
            <div
              className="verba-edge-label-wrap"
              style={{ transform: `translate(-50%,-50%) translate(${labelX}px,${labelY - 16}px)` }}
            >
              <span className="verba-edge-label">{String(label)}</span>
            </div>
          </EdgeLabelRenderer>
        ) : null}
        <EdgeLabelRenderer>
          <div
            className={"verba-edge-mid" + (selected || hover ? " show" : "")}
            style={{ transform: `translate(-50%,-50%) translate(${labelX}px,${labelY}px)` }}
            onMouseEnter={() => setHover(true)}
            onMouseLeave={() => setHover(false)}
          >
            <button
              className="verba-edge-del"
              title={labels["edge.delete"] ?? "删除连线"}
              onClick={(e) => { e.stopPropagation(); deleteElements({ edges: [{ id }] }); }}
            >
              ×
            </button>
          </div>
        </EdgeLabelRenderer>
      </>
    );
  };
}

function defToFlow(def: WorkflowDef): { nodes: Node<VerbaData>[]; edges: Edge[] } {
  const nodes: Node<VerbaData>[] = (def.nodes ?? []).map((n) => ({
    id: n.id,
    type: "verba",
    position: n.position ?? { x: 0, y: 0 },
    data: { title: n.title, kind: n.type, status: "pending", inputs: n.type === "start" ? def.inputs ?? [] : undefined, iterates: n.iterates }
  }));
  const edges: Edge[] = (def.edges ?? []).map((e) => ({
    id: e.id,
    type: "deletable",
    source: e.source,
    target: e.target,
    sourceHandle: e.sourceHandle ?? undefined,
    targetHandle: e.targetHandle ?? undefined,
    label: e.branch ?? undefined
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

function Canvas() {
  const [nodes, setNodes] = useState<Node<VerbaData>[]>([]);
  const [edges, setEdges] = useState<Edge[]>([]);
  const [labels, setLabels] = useState<Record<string, string>>({});
  const [readonly, setReadonly] = useState(false);
  const metaRef = useRef({ version: 1, id: "", name: "", description: "" });
  const suppressEmit = useRef(false);
  const rf = useReactFlow();
  const nodesRef = useRef<Node<VerbaData>[]>([]);
  const edgesRef = useRef<Edge[]>([]);
  const readonlyRef = useRef(false);
  nodesRef.current = nodes;
  edgesRef.current = edges;
  readonlyRef.current = readonly;

  const nodeTypes = useMemo(() => ({ verba: makeVerbaNode(labels) }), [labels]);
  const edgeTypes = useMemo(() => ({ deletable: makeDeletableEdge(labels) }), [labels]);

  const emitGraph = useCallback((ns: Node<VerbaData>[], es: Edge[]) => {
    if (suppressEmit.current || readonlyRef.current) return;
    bridge.emit("graph.changed", flowToDef(metaRef.current, ns, es));
  }, []);

  const onNodesChange = useCallback(
    (changes: NodeChange<Node<VerbaData>>[]) => {
      const next = applyNodeChanges(changes, nodesRef.current);
      setNodes(next);
      const structural = changes.some(
        (c) => c.type === "position" || c.type === "remove" || c.type === "add" || c.type === "replace"
      );
      if (structural) emitGraph(next, edgesRef.current);
    },
    [emitGraph]
  );

  const onEdgesChange = useCallback(
    (changes: EdgeChange<Edge>[]) => {
      const next = applyEdgeChanges(changes, edgesRef.current);
      setEdges(next);
      const structural = changes.some((c) => c.type === "remove" || c.type === "add" || c.type === "replace");
      if (structural) emitGraph(nodesRef.current, next);
    },
    [emitGraph]
  );

  const onConnect = useCallback(
    (conn: Connection) => {
      const branch = conn.sourceHandle === "true" || conn.sourceHandle === "false" ? conn.sourceHandle : null;
      const next = addEdge(
        { ...conn, type: "deletable", id: `e-${conn.source}-${conn.target}-${Date.now()}`, label: branch ?? undefined },
        edgesRef.current
      );
      setEdges(next);
      emitGraph(nodesRef.current, next);
    },
    [emitGraph]
  );

  const onNodeClick = useCallback((_: unknown, node: Node<VerbaData>) => {
    bridge.emit("node.selected", { nodeId: node.id });
  }, []);

  const onNodeDoubleClick = useCallback((_: unknown, node: Node<VerbaData>) => {
    if ((node.data as VerbaData)?.iterates) bridge.emit("node.enter", { nodeId: node.id });
  }, []);

  const onNodeDragStop = useCallback((_: unknown, node: Node<VerbaData>) => {
    if ((node.data as VerbaData)?.iterates) return;
    const cx = node.position.x + NODE_W / 2;
    const cy = node.position.y + 40;
    const target = nodesRef.current.find((n) => n.id !== node.id && (n.data as VerbaData)?.iterates
      && Math.abs(cx - (n.position.x + NODE_W / 2)) < NODE_W * 0.6
      && Math.abs(cy - (n.position.y + 40)) < 60);
    if (target) bridge.emit("node.move", { nodeId: node.id, target: target.id });
  }, []);

  const autoLayout = useCallback(() => {
    const nds = nodesRef.current;
    const es = edgesRef.current;
    const indeg: Record<string, number> = {};
    nds.forEach((n) => (indeg[n.id] = 0));
    es.forEach((e) => { if (indeg[e.target] !== undefined) indeg[e.target]++; });
    const level: Record<string, number> = {};
    nds.forEach((n) => (level[n.id] = 0));
    const adj: Record<string, string[]> = {};
    es.forEach((e) => { (adj[e.source] ||= []).push(e.target); });
    const ind = { ...indeg };
    const q = nds.filter((n) => indeg[n.id] === 0).map((n) => n.id);
    while (q.length) {
      const u = q.shift()!;
      for (const v of adj[u] || []) {
        level[v] = Math.max(level[v], level[u] + 1);
        if (--ind[v] === 0) q.push(v);
      }
    }
    const byLevel: Record<number, string[]> = {};
    nds.forEach((n) => { (byLevel[level[n.id]] ||= []).push(n.id); });
    const pos: Record<string, { x: number; y: number }> = {};
    Object.keys(byLevel).map(Number).sort((a, b) => a - b).forEach((L) => {
      const ids = byLevel[L];
      const n = ids.length;
      ids.forEach((id, i) => { pos[id] = { x: (i - (n - 1) / 2) * 300, y: L * 170 }; });
    });
    const next = nds.map((n) => ({ ...n, position: pos[n.id] ?? n.position }));
    setNodes(next);
    setTimeout(() => rf.fitView({ padding: 0.2 }), 0);
    emitGraph(next, es);
  }, [rf, emitGraph]);

  const requestAdd = useCallback(
    (kind: NodeType, clientX?: number, clientY?: number) => {
      const pos = (clientX != null && clientY != null)
        ? rf.screenToFlowPosition({ x: clientX, y: clientY })
        : rf.screenToFlowPosition({ x: window.innerWidth / 2, y: window.innerHeight / 3 });
      bridge.emit("node.addRequest", { type: kind, position: { x: Math.round(pos.x), y: Math.round(pos.y) } });
    },
    [rf]
  );

  const onDrop = useCallback((e: DragEvent) => {
    e.preventDefault();
    const kind = e.dataTransfer.getData("application/verba-node") as NodeType;
    if (kind) requestAdd(kind, e.clientX, e.clientY);
  }, [requestAdd]);

  const onDragOver = useCallback((e: DragEvent) => {
    e.preventDefault();
    e.dataTransfer.dropEffect = "copy";
  }, []);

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
          setReadonly(!!def.readonly);
          // 自适应视口后再允许上报（避免加载/尺寸变化触发误报改动）
          setTimeout(() => {
            rf.fitView({ padding: 0.2 });
            suppressEmit.current = false;
          }, 0);
          break;
        }
        case "run.reset":
          setNodes((ns) => ns.map((n) => ({ ...n, data: { ...n.data, status: "pending" } })));
          setEdges((es) => es.map((e) => ({ ...e, animated: false })));
          break;
        case "run.status": {
          const { nodeId, status } = msg.payload;
          setNodes((ns) => ns.map((n) => (n.id === nodeId ? { ...n, data: { ...n.data, status } } : n)));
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
        case "node.update": {
          const { nodeId, title, type } = msg.payload;
          setNodes((ns) =>
            ns.map((n) =>
              n.id === nodeId
                ? { ...n, data: { ...n.data, title: title ?? n.data.title, kind: (type ?? n.data.kind) } }
                : n
            )
          );
          break;
        }
        case "node.add": {
          const { id, type, title, position } = msg.payload;
          const node: Node<VerbaData> = {
            id, type: "verba", position,
            data: { title, kind: type, status: "pending" },
            selected: true
          };
          setNodes((ns) => [...ns.map((n) => ({ ...n, selected: false })), node]);
          break;
        }
        case "node.badge": {
          const { nodeId, level, message } = msg.payload;
          setNodes((ns) => ns.map((n) => n.id === nodeId
            ? { ...n, data: { ...n.data, badge: level ? { level, message } : undefined } }
            : n));
          break;
        }
        case "load.strings":
          setLabels((msg.payload as Record<string, string>) ?? {});
          break;
        case "set.readonly":
          setReadonly(!!(msg.payload as { readonly?: boolean })?.readonly);
          break;
        case "clear":
          setNodes([]);
          setEdges([]);
          break;
        case "focus.node": {
          const { nodeId } = msg.payload;
          const nd = rf.getNode(nodeId);
          if (nd) {
            rf.setCenter(nd.position.x + NODE_W / 2, nd.position.y + 40, { zoom: 1, duration: 300 });
          }
          break;
        }
        default:
          break;
      }
    };
    onHostMessage(handle);
    notifyReady();
  }, []);

  useEffect(() => {
    (window as unknown as { __verba_autolayout?: () => void }).__verba_autolayout = () => autoLayout();
    return () => { delete (window as unknown as { __verba_autolayout?: () => void }).__verba_autolayout; };
  }, [autoLayout]);

  return (
    <div style={{ width: "100%", height: "100%", position: "relative" }} onDrop={onDrop} onDragOver={onDragOver}>
      {!readonly && (
        <div className="verba-palette">
          <div className="verba-palette-title">{labels["palette.add"] ?? "添加节点"}</div>
          {PALETTE.map((k) => (
            <button
              key={k}
              className="verba-palette-btn"
              draggable
              onDragStart={(e) => { e.dataTransfer.setData("application/verba-node", k); e.dataTransfer.effectAllowed = "copy"; }}
              onClick={() => requestAdd(k)}
            >
              <span className="verba-palette-icon">{KIND_ICON[k]}</span>
              <span>{labels[`node.${k}`] ?? KIND_LABEL[k]}</span>
            </button>
          ))}
        </div>
      )}
      <ReactFlow
        nodes={nodes}
        edges={edges}
        nodeTypes={nodeTypes}
        edgeTypes={edgeTypes}
        defaultEdgeOptions={{ type: "deletable", markerEnd: { type: MarkerType.ArrowClosed } }}
        onNodesChange={onNodesChange}
        onEdgesChange={onEdgesChange}
        onConnect={onConnect}
        onNodeClick={onNodeClick}
        onNodeDoubleClick={onNodeDoubleClick}
        onNodeDragStop={onNodeDragStop}
        nodesDraggable={!readonly}
        nodesConnectable={!readonly}
        elementsSelectable
        deleteKeyCode={readonly ? null : ["Delete", "Backspace"]}
        fitView
        proOptions={{ hideAttribution: true }}
      >
        <Background />
        <Controls />
        {!readonly && <MiniMap pannable zoomable />}
      </ReactFlow>
    </div>
  );
}

export default function App() {
  return (
    <ReactFlowProvider>
      <Canvas />
    </ReactFlowProvider>
  );
}
