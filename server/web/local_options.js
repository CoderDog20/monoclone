"use strict";

window.LocalOptions = (() => {
  const fields = [
    { key: "num_ctx", label: "Context length", min: 2048, max: 131072, step: 2048 },
    { key: "repeat_penalty", label: "Repeat penalty", min: 0, max: 1, step: 0.05 },
    { key: "think_budget", label: "Thinking limit", min: 0, max: 8000, step: 1 },
    { key: "answer_limit", label: "Answer limit", min: 0, max: 4000, step: 1 },
    { key: "keep_loaded_minutes", label: "Keep loaded (minutes)", min: 0, max: 60, step: 1 },
  ];

  function html(values) {
    return fields.map(({ key, label, min, max, step }) => {
      const value = values[key];
      return `<label class="local-option"><span>${label}</span><input type="number" data-local-option="${key}"
        min="${min}" max="${max}" step="${step}" placeholder="Default" value="${Number.isFinite(value) ? value : ""}"></label>`;
    }).join("");
  }

  function update(values, input) {
    const field = fields.find(({ key }) => key === input.dataset.localOption);
    if (!field) return false;
    const value = input.valueAsNumber;
    if (Number.isFinite(value)) {
      const normalized = Math.max(field.min, Math.min(field.max, value));
      values[field.key] = field.step === 1 || field.key === "num_ctx" ? Math.round(normalized) : normalized;
      input.value = values[field.key];
    } else {
      delete values[field.key];
    }
    return true;
  }

  function request(values) {
    const result = {};
    for (const field of fields) {
      const v = values[field.key];
      if (Number.isFinite(v)) result[field.key] = field.key === "repeat_penalty" ? v + 1 : v;
    }
    return result;
  }

  return { html, update, request };
})();
