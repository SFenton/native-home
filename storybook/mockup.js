function frame(url, title) {
  const iframe = document.createElement("iframe");
  iframe.className = "mockup-frame";
  iframe.src = url;
  iframe.title = title;
  return iframe;
}

export function pageFrame(path, title) {
  const encoded = path.split("/").map(encodeURIComponent).join("/");
  return frame(`/mockups/${encoded}`, title);
}

export function urlFrame(url, title) {
  return frame(url, title);
}
