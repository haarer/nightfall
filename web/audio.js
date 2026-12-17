// Call directly from the play gesture, before awaiting anything else.
export async function createMusic() {
  const context = new AudioContext({ latencyHint: 'interactive' });
  try {
    await Promise.all([
      context.resume(),
      context.audioWorklet.addModule(new URL('./synth.js', import.meta.url)),
    ]);
    const synth = new AudioWorkletNode(context, 'nightfall', {
      numberOfInputs: 0,
      outputChannelCount: [2],
    });
    const volume = context.createGain();
    volume.gain.value = 0.75;
    let epoch;
    let elapsed = 0;
    synth.port.onmessage = ({ data }) => { epoch = data; };
    synth.connect(volume).connect(context.destination);

    return {
      context,
      time() {
        if (epoch === undefined || context.state !== 'running') return elapsed;
        // Extrapolate between device timestamps, but not across a suspension.
        const stamp = context.getOutputTimestamp?.();
        const age = stamp?.performanceTime ? (performance.now() - stamp.performanceTime) / 1000 : Infinity;
        const audible = age < 0.1
          ? stamp.contextTime + age
          : context.currentTime - (context.baseLatency || 0) - (context.outputLatency || 0);
        elapsed = Math.max(elapsed, Math.min(context.currentTime, audible) - epoch);
        return elapsed;
      },
    };
  } catch (error) {
    await context.close();
    throw error;
  }
}
