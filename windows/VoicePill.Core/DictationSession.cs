namespace VoicePill.Core;

public enum DictationState
{
    Idle,
    LoadingModel,
    Recording,
    Transcribing
}

public sealed class DictationSession
{
    public DictationState State { get; private set; }

    public bool TryLoadModel() => TryTransition(DictationState.Idle, DictationState.LoadingModel);

    public bool TryStartRecording() => TryTransition(DictationState.Idle, DictationState.Recording);

    public bool TryStopRecording() => TryTransition(DictationState.Recording, DictationState.Transcribing);

    public void Reset() => State = DictationState.Idle;

    private bool TryTransition(DictationState from, DictationState to)
    {
        if (State != from)
            return false;

        State = to;
        return true;
    }
}
