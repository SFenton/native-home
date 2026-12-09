export default {
  stories: [
    "../storybook/**/*.stories.js",
    "../build/storybook-stories/**/*.stories.js",
  ],
  staticDirs: [
    {
      from: "../.agents/design/mockups",
      to: "/mockups",
    },
    {
      from: "../build/mockups-hub",
      to: "/hub",
    },
  ],
  framework: {
    name: "@storybook/html-vite",
    options: {},
  },
};
