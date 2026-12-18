"use strict";

// A draft belongs to the chat it was attached to, even if the user switches chats during upload.
window.pictureDraft = function ({ root, blocked, chat, upload, changed, report }) {
  const drafts = new Map();
  const current = () => {
    const id = chat();
    if (!drafts.has(id)) drafts.set(id, { pictures: [], pending: 0 });
    return drafts.get(id);
  };
  const picker = Object.assign(document.createElement("input"), {
    type: "file", accept: "image/*", multiple: true, hidden: true
  });
  document.body.append(picker);

  async function add(files) {
    const draft = current();
    const batch = Array.from(files).slice(0, Math.max(0, 4 - draft.pictures.length - draft.pending));
    if (!batch.length) { report("You can attach up to four pictures."); return; }
    draft.pending += batch.length;
    changed();
    for (const file of batch) {
      try {
        const blob = await resizePicture(file);
        const name = [...crypto.getRandomValues(new Uint8Array(16))]
          .map(byte => byte.toString(16).padStart(2, "0")).join("") + ".jpg";
        await upload(name, blob);
        draft.pictures.push({ name, url: URL.createObjectURL(blob) });
      } catch (error) {
        report(error.message || "The picture could not be attached.");
      } finally {
        draft.pending--;
        changed();
      }
    }
  }

  function hasImage(transfer) {
    return Array.from(transfer?.items || []).some(item => item.kind === "file" && item.type.startsWith("image/"));
  }

  function imageFiles(transfer) {
    const files = Array.from(transfer?.files || []).filter(file => file.type.startsWith("image/"));
    if (files.length) return files;
    return Array.from(transfer?.items || [])
      .filter(item => item.kind === "file" && item.type.startsWith("image/"))
      .map(item => item.getAsFile()).filter(Boolean);
  }

  picker.addEventListener("change", () => { const files = Array.from(picker.files); picker.value = ""; if (files.length) add(files); });
  document.addEventListener("paste", event => {
    if (blocked() || !event.target.closest(root)) return;
    const files = imageFiles(event.clipboardData);
    if (!files.length) return;
    event.preventDefault();
    add(files);
  });
  document.addEventListener("dragover", event => {
    if (!blocked() && event.target.closest(root) && hasImage(event.dataTransfer)) {
      event.preventDefault();
      event.dataTransfer.dropEffect = "copy";
    }
  });
  document.addEventListener("drop", event => {
    if (blocked() || !event.target.closest(root)) return;
    const files = imageFiles(event.dataTransfer);
    if (!files.length) return;
    event.preventDefault();
    add(files);
  });

  return {
    get items() { return current().pictures; },
    get pending() { return current().pending; },
    pick() { picker.click(); },
    remove(name) {
      const draft = current();
      const index = draft.pictures.findIndex(item => item.name === name);
      if (index >= 0) {
        URL.revokeObjectURL(draft.pictures[index].url);
        draft.pictures.splice(index, 1);
        changed();
      }
    },
    take() {
      const draft = current();
      const links = draft.pictures.map(item => {
        URL.revokeObjectURL(item.url);
        return "![picture](mc-image:" + item.name + ")";
      });
      drafts.delete(chat());
      return links;
    },
  };
};

async function resizePicture(file) {
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    const ratio = Math.min(1, 1600 / Math.max(image.naturalWidth, image.naturalHeight));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(image.naturalWidth * ratio));
    canvas.height = Math.max(1, Math.round(image.naturalHeight * ratio));
    const context = canvas.getContext("2d");
    context.fillStyle = "#fff";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    const blob = await new Promise(resolve => canvas.toBlob(resolve, "image/jpeg", 0.85));
    if (!blob) throw new Error("Could not encode the image.");
    return blob;
  } catch {
    throw new Error("That picture could not be read.");
  } finally {
    URL.revokeObjectURL(url);
  }
}
