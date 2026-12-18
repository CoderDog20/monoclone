"use strict";

(() => {
  const viewer = document.createElement("dialog");
  viewer.className = "picture-viewer";
  viewer.setAttribute("aria-label", "Chat picture");
  viewer.innerHTML = '<img alt=""><button type="button" aria-label="Close picture">×</button>';
  document.body.append(viewer);
  const picture = viewer.querySelector("img");
  const close = viewer.querySelector("button");
  close.addEventListener("click", () => viewer.close());
  viewer.addEventListener("click", event => { if (event.target === viewer) viewer.close(); });
  viewer.addEventListener("close", () => picture.removeAttribute("src"));

  function open(target) {
    if (!(target instanceof HTMLImageElement) || !target.matches("img[data-pic]") || !target.complete || !target.naturalWidth) return;
    picture.src = target.currentSrc || target.src;
    picture.alt = target.alt || "Chat picture";
    viewer.showModal();
    close.focus();
  }

  document.addEventListener("click", event => open(event.target));
  document.addEventListener("keydown", event => {
    if ((event.key === "Enter" || event.key === " ") && event.target.matches?.("img[data-pic]")) {
      event.preventDefault();
      open(event.target);
    }
  });
})();
