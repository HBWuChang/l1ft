import {compileStreaming} from './transfer.mjs';
const module = await compileStreaming(fetch('./transfer.wasm'));
const instance = await module.instantiate({});
instance.invokeMain();
