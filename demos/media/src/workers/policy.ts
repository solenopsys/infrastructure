// The trusted route supplies the only allowed trunk and tenant.
declare function __host(name: string): string;
type Call = {
  kind: "incoming" | "browser" | "dictation" | "transfer";
  scope: string;
  id: number;
  caller: string;
  dialed: string;
  ai: boolean;
  trunk: boolean;
};
type Decision = "ai" | "human" | "reject" | "ignore";

function decide(call: Call): Decision {
  if (call.kind === "transfer") {
    if (call.trunk) return "human";
    return "ignore";
  }
  if (call.ai) return "ai";
  if (call.trunk) return "human";
  return "reject";
}
decide(JSON.parse(__host("")));
