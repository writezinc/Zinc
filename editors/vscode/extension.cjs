'use strict';
const path = require('node:path');
const {workspace} = require('vscode');
const {LanguageClient, TransportKind} = require('vscode-languageclient/node');
let client;

async function activate(context) {
  // A Zinc checkout's own server, when the user points at one, else the bundled copy.
  const zinc = workspace.isTrusted ? workspace.getConfiguration('zinc').get('zincPath', '') : '';
  const serverOptions = zinc ? {command: zinc, args: ['lsp']}
    : {module: path.join(context.extensionPath, 'server', 'server.cjs'), transport: TransportKind.stdio};
  client = new LanguageClient('zinc', 'Zinc Language Server', serverOptions,
    {documentSelector: [{scheme: 'file', language: 'zinc'}, {scheme: 'untitled', language: 'zinc'}],
      initializationOptions: {trusted: workspace.isTrusted,
        compilerPath: workspace.isTrusted ? workspace.getConfiguration('zinc').get('compilerPath', '') : '',
        formatterPath: workspace.isTrusted ? workspace.getConfiguration('zinc').get('formatterPath', '') : ''}});
  context.subscriptions.push(client);
  await client.start();
}

async function deactivate() {
  if (client) await client.stop();
}
module.exports = {activate, deactivate};
