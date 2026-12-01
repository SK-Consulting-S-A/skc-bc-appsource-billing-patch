// gh-aw may configure Copilot Pi models for Chat Completions (v0.89.21 always
// did; v1.0.1 falls back to it for models missing from Pi's catalog). GPT-6
// Luna and Sol require Responses. Use a private copy of the generated Pi
// config: gh-aw mounts the original agent directory read-only in the sandbox.
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const supportedModels = new Set(['gpt-6-luna', 'gpt-6.2-sol']);
// gh-aw v1.0.1 writes this non-secret placeholder; AWF injects the credential.
const gatewayPlaceholderKey = 'awf-proxy';

const gatewayApis = ['openai-completions', 'openai-responses', 'anthropic-messages', 'google-generative-ai'];

// Extra v1.0.1 entries (sub-agents) share the provider endpoint; reject any
// entry that could redirect traffic or inject headers.
function isGatewayModel(model) {
    return model && typeof model === 'object' && !Array.isArray(model) &&
        typeof model.id === 'string' && model.id.length > 0 &&
        model.baseUrl === undefined && model.provider === undefined && model.headers === undefined &&
        (model.api === undefined || gatewayApis.includes(model.api));
}

function isInternalGatewayHost(hostname, env) {
    if (hostname === 'api-proxy') return true;
    if (hostname !== 'host.docker.internal' || !env.HOSTALIASES ||
        (env.GH_AW_API_PROXY_HOST_BRIDGE && env.GH_AW_API_PROXY_HOST_BRIDGE !== hostname)) return false;
    try {
        return fs.readFileSync(env.HOSTALIASES, 'utf8').split(/\r?\n/).some(line => {
            const [alias, target] = line.replace(/#.*/, '').trim().split(/\s+/);
            return alias === 'api-proxy' && (target === 'localhost' || target === '127.0.0.1');
        });
    } catch {
        return false;
    }
}

function prepareAgentDirectory(env = process.env) {
    const modelId = env.GH_AW_PI_MODEL_ID;
    const originalDir = env.PI_CODING_AGENT_DIR;
    if (!supportedModels.has(modelId) || env.GH_AW_PI_MODEL !== `copilot/${modelId}` ||
        env.GH_AW_LLM_PROVIDER !== 'github' || !originalDir || !path.isAbsolute(originalDir) ||
        (env.GH_AW_PI_MODELS_JSON_PATH && env.GH_AW_PI_MODELS_JSON_PATH !== path.join(originalDir, 'models.json')) ||
        env.GH_AW_PI_GATEWAY_SECRET_ENV !== 'COPILOT_GITHUB_TOKEN') {
        throw new Error('Unexpected Pi model or gateway configuration; refusing to change its API.');
    }

    const originalConfig = path.join(originalDir, 'models.json');
    if (!fs.existsSync(originalConfig)) {
        throw new Error('gh-aw did not write models.json (the model may be unavailable to this workflow); see the [gh-aw/pi-models-json] log.');
    }
    const original = JSON.parse(fs.readFileSync(originalConfig, 'utf8'));
    const gateway = original.providers?.['aw-gateway'];
    const definitionError = !gateway ? 'missing_gateway'
        : !['openai-completions', 'openai-responses'].includes(gateway.api) ? 'unsupported_api'
        : ![gatewayPlaceholderKey, env.GH_AW_PI_GATEWAY_SECRET_ENV].includes(gateway.apiKey) ? 'unexpected_api_key'
        : !Array.isArray(gateway.models) || gateway.models[0]?.id !== modelId ? 'unexpected_primary_model'
        : !gateway.models.every(isGatewayModel) ? 'unexpected_model_entry'
        : gateway.headers !== undefined ? 'unexpected_headers'
        : '';
    if (definitionError) {
        throw new Error(`Unexpected aw-gateway model definition (${definitionError}); refusing to change its API.`);
    }
    const endpoint = new URL(gateway.baseUrl);
    if (endpoint.protocol !== 'http:' || !isInternalGatewayHost(endpoint.hostname, env) || !endpoint.port ||
        endpoint.pathname !== '/' || endpoint.search || endpoint.hash) {
        throw new Error('Unexpected aw-gateway endpoint; refusing to route outside the firewall.');
    }

    const temporaryDir = fs.mkdtempSync(path.join(os.tmpdir(), 'gh-aw-pi-responses-'));
    try {
        const agentDir = path.join(temporaryDir, 'agent');
        // Keep staged extensions at their original paths so their module imports
        // resolve exactly as they would without this driver.
        fs.cpSync(originalDir, agentDir, {
            recursive: true,
            filter: source => path.basename(source) !== 'extensions',
        });
        const primary = gateway.models[0];
        if (gateway.api !== 'openai-responses' || (primary.api !== undefined && primary.api !== 'openai-responses')) {
            const modelConfig = path.join(agentDir, 'models.json');
            gateway.api = 'openai-responses';
            if (primary.api !== undefined) primary.api = 'openai-responses';
            fs.rmSync(modelConfig);
            fs.writeFileSync(modelConfig, JSON.stringify(original), { mode: 0o600 });
        }
        return { temporaryDir, agentDir, modelId, originalDir };
    } catch (error) {
        fs.rmSync(temporaryDir, { recursive: true, force: true });
        throw error;
    }
}

function piArguments(modelId, runnerTemp, originalDir) {
    if (!supportedModels.has(modelId) || !runnerTemp || !path.isAbsolute(runnerTemp) ||
        !originalDir || !path.isAbsolute(originalDir))
        throw new Error('Missing Pi model or runner action directory.');

    const actionsDir = path.join(runnerTemp, 'gh-aw', 'actions');
    const extensions = ['pi_provider.cjs', 'pi_steering_extension.cjs'].map(name => path.join(actionsDir, name));
    if (extensions.some(extension => !fs.existsSync(extension)))
        throw new Error('Required gh-aw Pi extension is missing.');
    if (modelId === 'gpt-6-luna') {
        // Custom workflow steps stage files under RUNNER_TEMP, not the /tmp
        // directory used by the generated models.json.
        const solReview = path.join(runnerTemp, 'gh-aw', 'pi-agent-dir', 'extensions', 'sol-review.js');
        if (!fs.existsSync(solReview)) throw new Error('Staged Sol review extension is missing.');
        extensions.push(solReview);
    }

    // Triage reasoning level; the default (medium) left questions the source could answer.
    return ['--print', '--mode', 'json', '--no-session', '--model', `aw-gateway/${modelId}`, '--thinking', 'xhigh',
        ...extensions.flatMap(extension => ['--extension', extension])];
}

async function runDriver(env = process.env, spawnPi = spawn) {
    const { temporaryDir, agentDir, modelId, originalDir } = prepareAgentDirectory(env);
    try {
        const args = piArguments(modelId, env.RUNNER_TEMP, originalDir);
        const prompt = env.GH_AW_PROMPT;
        if (!prompt || !fs.existsSync(prompt)) throw new Error('gh-aw Pi prompt is missing.');

        const child = spawnPi('pi', args, {
            env: { ...env, PI_CODING_AGENT_DIR: agentDir },
            stdio: ['pipe', 'inherit', 'inherit'],
        });
        const forwardSignal = () => child.kill('SIGTERM');
        process.on('SIGTERM', forwardSignal);
        process.on('SIGINT', forwardSignal);
        try {
            const completed = new Promise((resolve, reject) => {
                child.once('error', reject);
                child.once('close', (code, signal) => resolve(signal ? 1 : code ?? 1));
            });
            const input = fs.createReadStream(prompt);
            let streamFailed = false;
            const failStream = error => {
                if (error.code === 'EPIPE') return;
                streamFailed = true;
                console.error(`Pi prompt stream failed: ${error.message}`);
                child.kill('SIGTERM');
            };
            input.on('error', error => {
                child.stdin.end();
                failStream(error);
            });
            child.stdin.on('error', failStream);
            input.pipe(child.stdin);
            const code = await completed;
            input.destroy();
            return streamFailed ? 1 : code;
        } finally {
            process.off('SIGTERM', forwardSignal);
            process.off('SIGINT', forwardSignal);
        }
    } finally {
        fs.rmSync(temporaryDir, { recursive: true, force: true });
    }
}

if (require.main === module) {
    runDriver().then(code => { process.exitCode = code; }).catch(error => {
        console.error(`Pi Responses driver failed: ${error.message}`);
        process.exitCode = 1;
    });
}

module.exports = { prepareAgentDirectory, piArguments, runDriver };