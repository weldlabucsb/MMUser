function wfl = kpControl(chIdx,V0,f,alpha,beta,nCycle,rampTime,isInverted,initialDepth,isBm, bmTime, holdTime, isReference, isPulseLattice, pulseDepth)
% Trained KP waveform for one AWG channel, as used by the waveform generator.
%   ramp -> [hold for holdTime] -> modulation (or static reference) -> [BM ramp-down]
% holdTime    seconds at the ramp's end value before the mod starts (0 = no hold)
% isReference true: no modulation; each beam held at its DC depth for nCycle/f
%             (needs kpp.getKpRefData training for this V0 and alpha)
%
% The kpp object is kept in memory between calls and only reloaded when a newer
% KppData file appears (or the newest one changes), so most shots skip the load.
% To force a reload:  clear kpControl
arguments
    chIdx
    V0
    f
    alpha
    beta
    nCycle
    rampTime
    isInverted = true
    initialDepth = V0
    isBm = false
    bmTime double = 1e-6
    holdTime double = 0
    isReference logical = false
    isPulseLattice logical = false
    pulseDepth = initialDepth
end

persistent kppCache cachePath cacheDate

folderPath = "B:\_Li\_LithiumData\HardwareLogs\KpPredistortionData";
% dataName = "KppData_2026_04_20_16_40_41.mat";
% dataPath = fullfile(folderPath,dataName);
dataPath = findLatestFile(folderPath);

% Reload only if this is a different file, or the same file has been rewritten
fileInfo = dir(dataPath);
isNew = isempty(kppCache) || ~strcmp(string(cachePath),string(dataPath)) ...
    || (~isempty(fileInfo) && fileInfo(1).datenum ~= cacheDate);
if isNew
    try
        kppNew = loadVar(dataPath,"kpp");
        kppCache = kppNew;
        cachePath = dataPath;
        cacheDate = fileInfo(1).datenum;
        fprintf("kpControl: loaded %s\n", dataPath);
    catch ME
        % e.g. a training session is still writing the newest file
        if isempty(kppCache)
            rethrow(ME);
        end
        warning("kpControl:reload","Could not load %s (%s). Using the previously loaded %s.", ...
            dataPath, ME.message, cachePath);
    end
end

kpp = kppCache;
% Settings for this shot are set on every call, so the cached object carries nothing over
kpp.IsInverted = isInverted;
kpp.InitialDepth = initialDepth;
kpp.IsRampUpModulation = false;
wfl = kpp.predictKp(chIdx,V0,f,alpha,beta,nCycle,rampTime,isBm, 1, bmTime, holdTime, isReference);
end
