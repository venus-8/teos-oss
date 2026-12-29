// Contract shared by the runner halves (tree/checks and executor).

export type Reply = {
  status: number;
  reason: string;
  statusLine: string;
  headers: [string, string][];
  rawHead: Uint8Array;
  body: Uint8Array;
  bodyComplete: boolean;
  method: string;
  times: { sent: number; firstByte: number; lastByte: number };
  closed: "no" | "fin" | "reset";
  interim: Reply[];
};

export type LogLine = { raw: string; at: number; json: any };

/** A check returns Problem[], empty when all is well. */
export type Problem = string;
