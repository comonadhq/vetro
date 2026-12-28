import coreWebVitals from "eslint-config-next/core-web-vitals";

const eslintConfig = [
  { ignores: ["src/lib/vendor/**"] },
  ...coreWebVitals,
];

export default eslintConfig;
