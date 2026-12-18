# Audit findings

One JSON file per audit area, written by parallel audit agents and merged into `prompts/backlog.json` after adversarial verification. Each file is an array of findings:

```json
{"id": "MEMO-01", "area": "Memo", "title": "Short statement of the defect",
 "evidence": "file:line, quoted code or copy, or screenshot path and what it shows",
 "severity": "critical | high | medium | low",
 "impact": "What a first-time user experiences",
 "fix": "A general fix, not a special case",
 "check": "The observable check that proves it fixed"}
```

Severity: critical = crash, data loss, privacy or authority breach; high = dead end, wrong answer, silent failure, broken accessibility, or something every user hits; medium = inconsistency or friction most users notice; low = polish.
