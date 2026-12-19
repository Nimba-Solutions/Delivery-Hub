#!/usr/bin/env node
// PreToolUse guard: block `git push` that targets main/master.
// Claude Code passes the tool call as JSON on stdin. Exit 2 blocks the call and
// shows stderr to the model. Any other outcome leaves the normal permission flow alone.
const { execFileSync } = require("node:child_process");

let raw = "";
process.stdin.on("data", (d) => (raw += d));
process.stdin.on("end", () => {
  let input;
  try {
    input = JSON.parse(raw);
  } catch {
    process.exit(0);
  }
  const command = String(input?.tool_input?.command ?? "");
  const cwd = input?.cwd || process.cwd();
  const PROTECTED = /^(main|master)$/;

  for (const segment of command.split(/&&|\|\||[;|\n]/)) {
    const tokens = segment.trim().split(/\s+/).filter(Boolean);
    const gitAt = tokens.findIndex((t) => /^git(\.exe)?$/.test(t));
    const pushAt = tokens.indexOf("push");
    if (gitAt === -1 || pushAt <= gitAt) continue;

    // `git -C <dir> push` runs somewhere else; honour it when reading the branch.
    let dir = cwd;
    const cAt = tokens.indexOf("-C");
    if (cAt > gitAt && cAt < pushAt && tokens[cAt + 1]) dir = tokens[cAt + 1].replace(/^["']|["']$/g, "");

    const args = tokens.slice(pushAt + 1).filter((t) => !t.startsWith("-"));
    const refspecs = args.slice(1); // args[0] is the remote
    const targets = refspecs.map((r) =>
      r.replace(/^["'+]+|["']+$/g, "").split(":").pop().replace(/^refs\/heads\//, "")
    );

    let hit = targets.some((t) => PROTECTED.test(t));
    if (!hit && (refspecs.length === 0 || targets.includes("HEAD"))) {
      // No explicit branch: the push goes to the current branch's upstream.
      try {
        const branch = execFileSync("git", ["-C", dir, "rev-parse", "--abbrev-ref", "HEAD"], {
          encoding: "utf8",
          stdio: ["ignore", "pipe", "ignore"],
        }).trim();
        hit = PROTECTED.test(branch);
      } catch {
        hit = false;
      }
    }
    if (hit) {
      console.error(
        "BLOCKED: pushing to main/master requires explicit human approval. " +
          "Push a feature branch and open a PR instead."
      );
      process.exit(2);
    }
  }
  process.exit(0);
});
