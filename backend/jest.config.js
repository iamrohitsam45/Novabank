/** @type {import('jest').Config} */
module.exports = {
  testEnvironment: 'node',
  roots: ['<rootDir>/tests'],
  transform: { '^.+\\.[tj]s$': ['@swc/jest', { jsc: { parser: { syntax: 'typescript' }, target: 'es2022' }, module: { type: 'commonjs' } }] },
  // pdfkit pulls in fontkit, which ships as ES modules. Node can require() those, Jest cannot yet.
  transformIgnorePatterns: ['/node_modules/(?!(fontkit|@swc/helpers|restructure|unicode-properties|unicode-trie|dfa|clone|tiny-inflate|brotli|png-js|linebreak|@noble)/)'],
  setupFiles: ['<rootDir>/tests/env.ts'],
  testTimeout: 30_000,
  collectCoverageFrom: ['src/**/*.ts', '!src/server.ts', '!src/types/**', '!src/jobs/scheduler.ts'],
  coverageThreshold: { global: { lines: 80, functions: 80, statements: 80 } },
};
