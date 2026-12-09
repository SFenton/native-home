import { urlFrame } from "./mockup.js";

export default {
  title: "S+H Mockups/00 Hub",
  id: "mockups-hub",
  parameters: {
    layout: "fullscreen",
  },
};

export const AtlasHub = {
  name: "Atlas hub",
  render: () => urlFrame("/hub/index.html", "S+H mockup atlas hub"),
};

export const KitGallery = {
  name: "Kit gallery",
  render: () => urlFrame("/mockups/_kit/gallery.html", "S+H mockup component kit"),
};
