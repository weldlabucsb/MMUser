classdef KpPredistortion < handle
    %KPPREDISTORTION Summary of this class goes here
    %   Detailed explanation goes here

    properties
        Method = "LSTM" % Training method: LSTM, NARX, MLP, ILC
        NChannel = 2 % Number of training channels
        RunIdx = 1
        IterationIdx = 1
        SamplingRateAwg = 20e6 % keysight sampling rate
        SamplingRateMl = 20e6 % Machine learning sampling rate
        SamplingRateRamp = 100e6;
        SamplingRateRampSave = 1e6;
        NSampleScope = 1e6 % Number of samples on the scope
        SamplingRateScope = 1e9
        VoltageRange = [-1,0.8] % Keysight output voltage range
        PowerVoltageRange = [1,1.3] % Precilaser power PD voltage range
        FrequencyRange = [100e3,1.2e6] % Frequency range of modulation
        AmplitudeMaximum = [2.4, 4.7] / 2 % Maximum amplitude on the scope for KP1 and KP2
        ChirpDuration = 1e-3 % Duration of the chirp pulse
        SineDuration = 1e-3 % Duration of the sine pulse
        Beta = 0.8 % Reduction factor of AM modulation
        IgnoredTime = 1e-6 % Transient time after pulsing on the modulation
        DelayTimeEstimated = [1.85e-6,1.8e-6] % Estimated total delay time
        WindowSize = 400 % For calculating the amplitude and offset
        NOffset = 10 % Numbers of offset for pretraining data set
        NBatch = 5 % Numbers of runs per batch
        NIteration = 50     % Maximum number of outer DAgger loops
        ErrorThreshold  = 0.01;   % Acceptable average RMSE (e.g., 10 mV)
        IsIncludeAmpOffset = true % If we want to include amplitude and offset in the training
        IsNormalizeError = true % If we normalize the RMS error to the target offset
        IsCpu = true % If we use CPU to do training
        IsNormalizeToLaserPower = false % If we normalize the measurement to laser power
        IsUsingSpectrum = false % If we use spectrum AWG as the main AWG
        IsGuessUsingOldData = false % If we use old data to guess the starting point
        IsInverted = true % If we predict KP waveform using inverted condition
        IsRampUpModulation = true % If we want to ramp up the modulation in 1 us
        AlphaMaximum = 60;
        NGrid = 10;
        BandwidthPd = [10,11]*1e6
        RampTime = 10e-3
        InitialDepth = []
        AlphaListOverride = []
        FrequencyListOverride = []
        IsOverride = 0
        BmTime = 100e-6
        IsUseCorrection = 0 %Allows the use of a correction factor for the two lattices to account for differences between KD and AM Spec
        CorrFactor = [0.944, 1.25] % Guess for correction based on AM spectroscopy
        IsUseGenDatabase = 0; %Argument to allow saving and retrieving from an alternative dataset that saves and retrieves from a dataset with arguments that depend not on phase diagram parameters but generic parameters regarding the ramptimes, start and stop values, modulation depths and frequencies, and so on.
        IsFilterError = true % (NEW) Low-pass the scope trace (zero-phase Butterworth at ErrorFilterFreq) before computing the error and the ILC update in mod/reference training. Removes scope noise above the photodiode bandwidth.
        ErrorFilterFreq = 15e6 % (NEW) Cutoff [Hz] for IsFilterError. Keep well above the highest harmonic you care about (5 x 2.4 MHz = 12 MHz).
        EdgeTime = 2e-6 % (NEW) Mod/reference training: time at each end of the record left out of the error, and for mod refilled with the periodic waveform from the interior after each update, so turn-on/turn-off spikes neither drive the ILC nor inflate the error. 0 = previous behaviour (only IgnoredTime left out of the error).
        IsAdaptiveGain = true % (NEW) Mod training: after the first shot of each point, set the ILC gain from the measured response at the modulation frequency, P = AdaptiveGainTarget / g (limited to AdaptiveGainLimits). false = fixed gain 0.3 as before.
        AdaptiveGainTarget = 0.8 % (NEW) Desired fraction of the error removed per iteration (P*g). 1 = full correction; 0.8 leaves margin for harmonics, noise and the AOM nonlinearity.
        AdaptiveGainLimits = [0.15 1.2] % (NEW) Allowed range for the adaptive gain P
        PlotEvery = 1 % (NEW) Update the training plots every N iterations (1 = every iteration, as before; 0 = no plots). Plotting is a noticeable part of each iteration.
        IsSaveErrorHistory = false % (NEW) Store the error of every iteration with each trained mod waveform (for gain/convergence analysis). Off: only the best error is stored.
        NPatience = 8 % (NEW) Stop training a channel when its best error hasn't improved for this many iterations (it has hit the noise floor). The best measured waveform is what gets saved.
        IsAlignBeamTiming = true % (NEW) In predictKpMod, shift KP1's modulation so it lines up in time with KP2, using the scope alignment delays recorded when that waveform was trained. Waveforms trained before this was added carry no record and are left unshifted.
        PulseOffTime = 100e-6 % (NEW) Lattice pulse (predictKp/kpControl with isPulse): length [s] of the programmed lattices-off segment (both channels at VoltageRange(1), the AWG's idle -1 V) that ends the waveform after the pulse
        IsTrainedPulseLevel = false % (NEW) Lattice pulse: KP2's pulse level from trained data (getKpPulseData, stored in Dataset(2).KpPulse*) instead of the static calibration. Depths between trained ones are interpolated; outside the trained range predictKp stops with an error. KP1 always holds its trained end-of-mod level.
        PulseTrainWindow = [0.5e-6, 3e-6] % (NEW) getKpPulseData: window [s] after KP2's turn-on edge over which the trained pulse level is matched (default covers the < 3 us pulses)
        PulseSkew = NaN % (NEW) Lattice pulse: KP1 - KP2 delay of the light [s] used to switch both beams off together at the end of the pulse (positive = KP1 later, so KP1 is switched off earlier). Only the pulse/off segment is adjusted, never the mod. NaN = from the measureDelay alignment delays (the numbers the mod training uses); 0 = no correction; or the value checkKpPulse measures. Applied in whole AWG samples (5 ns at 200 MS/s).

    end

    properties (SetAccess = protected)
        ConsecutiveGood = 0;     
        BatchError = [1;1]; % Error of each batch
        BatchErrorStd = [0;0]; % Std of the error
        Scope % Scope device connection
        PulseAwg % Pulse AWG device connection
        MainAwg % Main AWG device connection
        Delay % Delay time measured from chirp pulse
        DelayFunc % Delay as a function of frequency measured from sine pulses
        Offset = [0,0]; % Offset voltage levels on the scope when laser is off
        Dataset % Data
        Network cell = cell(1,2) % Neural network
        NetworkLayers
        NetworkOptions 
        Error double = [1;1] % Error of each run
        IsTraining = false
    end

    properties (Constant)
        MainAwgAddress = "TCPIP0::172.16.0.3::inst0::INSTR"
        MainAwgAddress2 = "TCPIP::172.16.0.0::inst0";
        PulseAwgAddress = "TCPIP0::172.16.0.4::inst0::INSTR"
        ScopeAddress = "TCPIP0::172.16.0.7::inst0::INSTR"
    end

    properties (Transient)
        % (NEW) Set by the training GUI while training runs; never saved with the object
        IsStopRequested = false % stop after the grid point currently training (completed points are saved)
        ProgressFcn = [] % called with a struct after each trained grid point
    end

    properties (Dependent)
        NIgnoredSample % Number of ignored samples at the beginning and the end
    end

    methods
        function obj = KpPredistortion()
            
        end

        function nis = get.NIgnoredSample(obj)
            nis = round(obj.SamplingRateMl * obj.IgnoredTime);
        end

        function setHardware(obj)
            disp("Setting hardware...")
            %% Scope
            % obj.Scope = SiglentSDS2104XPlus(obj.ScopeAddress);
            obj.Scope = SiglentSDS2204XHD(obj.ScopeAddress); %For new scope
            obj.Scope.Duration = 10^round(log10(obj.ChirpDuration));
            obj.Scope.IsEnabled = [true,true,false,false];
            obj.Scope.TriggerSource = "External";
            obj.Scope.TriggerLevel = 1;
            obj.Scope.VerticalRange = [2.5,5,1.5,2];
            obj.Scope.VerticalOffset= [-1.24,-2.4,-0.75 + .02,0];
            obj.Scope.NSample = 10^round(log10(obj.ChirpDuration)) * obj.SamplingRateScope;
            obj.Scope.connect
            obj.Scope.set
            obj.Scope.startFromEdge

            %% Pulse AWG
            obj.PulseAwg = Keysight33500B(obj.PulseAwgAddress);
            obj.PulseAwg.SamplingRate = [1000,obj.PulseAwg.SamplingRateLimit/10];
            obj.PulseAwg.TriggerSource(2) = "Software";
            obj.PulseAwg.IsOutput = [false,true];
            obj.PulseAwg.OutputMode = ["Normal","Normal"];
            pulseWf = WaveformList("pulse",waveformOrigin = { ...
                ConstantWave(duration = 5e-6, offset =3)...
                });
            obj.PulseAwg.WaveformList = {[],pulseWf};
            obj.PulseAwg.OutputLoad(2) = "Infinity";
            obj.PulseAwg.connect
            obj.PulseAwg.set
            obj.PulseAwg.upload

            %% Main AWG
            wfl = WaveformList("const",waveformOrigin = { ...
                ConstantWave(duration = 1e-3, offset = -1)...
                });
            if ~obj.IsUsingSpectrum
                obj.MainAwg = Keysight33600A(obj.MainAwgAddress);
            else
                obj.MainAwg = SpectrumDN2662_02(obj.MainAwgAddress2);
            end
            obj.MainAwg.WaveformList = {wfl,wfl};
            obj.MainAwg.SamplingRate = [obj.SamplingRateAwg,obj.SamplingRateAwg];
            obj.MainAwg.TriggerSource = ["External","External"];
            obj.MainAwg.TriggerDelay = [1.131e-7,0]; %as of july 14th 2026 it waws 2.101e-7 (actual reading on MM was 1.051e-7) updated 10.8.2026
            obj.MainAwg.IsOutput = [true,true];
            obj.MainAwg.OutputMode = ["Normal","Normal"];
            obj.MainAwg.OutputLoad = ["Infinity","Infinity"];
            obj.MainAwg.Offset = [-1,-1];
            obj.MainAwg.connect
            obj.MainAwg.set
            obj.MainAwg.upload
            obj.PulseAwg.trigger
            obj.SamplingRateAwg = obj.MainAwg.SamplingRate(1);
            obj.SamplingRateMl = obj.MainAwg.SamplingRate(1);

        end

        function rollOff = PdRollOff(obj,chIdx,f)
            fc = obj.BandwidthPd(chIdx);
            rollOff = 1 / sqrt(1+(f/fc)^2);
        end

        function initializeDataset(obj)
            disp("Initializing dataset...")
            s.X = {};
            s.Y = {};
            s.XTarget = {};
            s.LaserPower = [];
            s.Harmonics = {};
            s.KpParameter = {};
            s.KpRampParameter = {};
            s.YRamp = {};
            s(2) = s;
            obj.Dataset = s;
            obj.RunIdx = 1;
            obj.IterationIdx = 1;
            obj.Error = [1;1];
            obj.BatchError = [1;1];
            obj.BatchErrorStd = [0;0]; 
        end

        function measureOffset(obj)
            disp("Measuring offset...")
            wfl = WaveformList("const",waveformOrigin = { ...
                ConstantWave(duration = obj.Scope.Duration * 1.2, offset = -1)...
                });
            obj.sendAndRead({wfl,wfl})
            pause(0.3)
            for chIdx = 1:obj.NChannel
                obj.Offset(chIdx) = mean(obj.Scope.Sample(chIdx,:));
            end
        end

        function getChirpData(obj)
            disp('Gathering initial seed data (Chirp)...');
            %% Generate a broad chirp to teach basic physics
            wf = LinearFrequencyRamp( ...
                duration = obj.ChirpDuration, ...
                amplitude= range(obj.VoltageRange), ...
                offset   = mean(obj.VoltageRange)/2, ...
                startFrequency = obj.FrequencyRange(1),...
                stopFrequency = obj.FrequencyRange(2),...
                samplingRate = obj.SamplingRateAwg ...
                );
            wfl = WaveformList("chirp",waveformOrigin = {wf});
            laserPower = obj.measureLaserPower;

            %% Execute hardware functions
            obj.sendAndRead({wfl,wfl})

            %% Align time delay, downsample, and store
            for chIdx = 1:obj.NChannel
                if obj.Method == "MLP" || obj.Method == "ILC"
                    obj.processData(chIdx,[],laserPower(chIdx),true,false);
                else
                    obj.processData(chIdx,[],laserPower(chIdx),true);
                    obj.RunIdx = obj.RunIdx + 1;
                end
            end
        end

        function measureDelay(obj)
            disp('Measuring frequency dependent delay...');
            % obj.setHardware
            nGrid = 20;
            fList = linspace(obj.FrequencyRange(1),obj.FrequencyRange(2),nGrid);
            obj.setScopeChirp
            pause(0.5)
            scopeSr = obj.SamplingRateScope;
            awgSr = obj.SamplingRateAwg;
            delay = [0;0];
            for ff = 1:nGrid
                %% Generate a broad chirp to teach basic physics
                wf = SineWave( ...
                    duration = obj.ChirpDuration, ...
                    amplitude= 0.8, ...
                    offset   = 0, ...
                    frequency = fList(ff),...
                    samplingRate = obj.SamplingRateAwg ...
                    );
                wfl = WaveformList("sine",waveformOrigin = {wf});

                %% Execute hardware functions
                obj.sendAndRead({wfl,wfl})

                %% Find delay
                T = 1/fList(ff);
                timeWindow = round(T * scopeSr * 70);
                sPerPeriod = round(T * scopeSr);
                startPoint = 3 * sPerPeriod + 1;
                endPoint = startPoint - 1 + timeWindow;
                for chIdx = 1:obj.NChannel
                    %% Resample data
                    if ff == 1
                        offset = round(obj.DelayTimeEstimated(chIdx) * scopeSr + sPerPeriod/10);
                    else
                        offset = round(delay(chIdx,ff-1) + sPerPeriod/10);
                    end
                    scopeRaw = obj.Scope.Sample(chIdx,:);
                    awgRaw = obj.MainAwg.WaveformList{chIdx}.Sample;
                    awgUp = resample(awgRaw, scopeSr, awgSr);
                    scopeRaw = scopeRaw(offset+startPoint:endPoint + offset);
                    awgUp = awgUp(startPoint:endPoint);
                    freq_resolution = scopeSr / numel(awgUp);
                    target_bin = round(fList(ff) / freq_resolution) + 1;

                    %% Compute delay
                    awgUp = awgUp - min(awgUp);
                    awgUp = awgUp ./ max(awgUp);
                    scopeRaw = scopeRaw - min(scopeRaw);
                    scopeRaw = scopeRaw ./ max(scopeRaw);

                    fft_sig1 = fft(awgUp);
                    fft_sig2 = fft(scopeRaw);
                    phase1 = angle(fft_sig1(target_bin));
                    phase2 = angle(fft_sig2(target_bin));
                    phase_diff = wrapToPi(phase1 - phase2);
                    measured_delay_sec = phase_diff / (2 * pi * fList(ff));

                    delay(chIdx,ff) = round(measured_delay_sec * scopeSr) + offset;

                    nPlot = delay(chIdx,ff) + sPerPeriod * 3;
                    x = obj.Scope.Sample(chIdx,:);
                    x = x(1:nPlot);
                    y = obj.MainAwg.WaveformList{chIdx}.Sample;
                    y = resample(y, scopeSr, awgSr);
                    y = [zeros(1,delay(chIdx,ff)),y];
                    y = y(1:nPlot);
                    x = x - min(x);
                    x = x ./ max(x);
                    y = y - min(y);
                    y = y ./ max(y);

                    %% Visualization
                    figure(9475+chIdx)
                    plot(1:nPlot,x,1:nPlot,y)
                    xlabel("Sample Index")
                    ylabel("Normalized Sample")
                    legend("Control Voltage","Scope Measurement Shifted")
                    title("KP" + chIdx + ", f = " + fList(ff)/1e6 + " MHz")
                end
            end

            %% Use SLM toolbox to do delay interpolation
            obj.DelayFunc = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                if delay(chIdx,1) > delay(chIdx,end)
                    slme = slmengine(fList,delay(chIdx,:), 'plot', 'on', 'decreasing', 'on');
                else
                    slme = slmengine(fList,delay(chIdx,:), 'plot', 'on', 'increasing', 'on');
                end
                obj.DelayFunc{chIdx} = @(f) round(slmeval(f,slme));
            end
            pause(1)
            % close all
        end

        function getKpModData(obj,V0)
            disp('ILC: gathering control voltage data under KP constraints...')
            tStart = tic; % own stopwatch: plain tic/toc is shared and gets restarted by other code (e.g. instrument drivers)
            %% Set parameters
            obj.setScopeSine
            pause(2);
            obj.setScopeSine;
            nGrid = obj.NGrid;
            if obj.IsOverride
                fList=obj.FrequencyListOverride;
            else
                fList = linspace(obj.FrequencyRange(1),obj.FrequencyRange(2),nGrid);
            end
            laserPower = obj.measureLaserPower;
            rampCalib = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                rampCalib{chIdx} = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            end
            ignoredPoints = max(obj.NIgnoredSample, round(obj.EdgeTime * obj.SamplingRateAwg)); % (NEW) edge window, see EdgeTime
            awgSr = obj.SamplingRateAwg;

            %% Training parameters
            nIter0 = 50;        % How many times to update the waveform
            PRange = [0.6,0.6]/2;        % The "Proportional" gain range
            PFunc = @(f) (-tanh(2 * (f-100e3)/(1.2e6-100e3)) + 1) * range(PRange) + PRange(1);
            lowPassFreq = 10e6; % Low pass filter for the feedback
            eth0 = obj.ErrorThreshold;

            %% Main loop
            isStopAll = false; % (NEW) set when a stop after the current grid point was requested
            for vv = 1:numel(V0)
                V0Target = obj.getInitialDepthTarget(V0(vv));
                if obj.IsOverride
                    alphaList=obj.AlphaListOverride;
                    
                else
                    alphaList = linspace(2*V0Target/V0(vv)/obj.Beta,obj.AlphaMaximum,nGrid);
                end
                nAlphaCounts=length(alphaList);
                nFreqCounts=length(fList);
                for aa = 1:nAlphaCounts
                    obj.setScopeRangeKp(V0(vv),alphaList(aa))
                    for ff = 1:nFreqCounts
                        %% Update training parameters
                        % if alphaList(aa) <= 6
                        %     nIter = nIter0 * 2;
                        % else
                        %     nIter = nIter0;
                        % end
                        nIter = nIter0;
                        P = PFunc(fList(ff)) * ones(1,obj.NChannel);
                        gEst = nan(1,obj.NChannel);   % (NEW) measured response at f [ML units per AWG V]
                        pAdapt = P;                   % (NEW) gain chosen from the first shot
                        % if fList(ff) >= 1.8e6
                        %     eth = eth0 * 1.6;
                        % else
                        %     eth = eth0;
                        % end
                        eth=eth0; %Trying to comment out this dependency on frequency

                        %% Prepare target and initial control waveform guess
                        targetWf = cell(1,2);
                        controlWfl = cell(1,2);
                        isExact = [false,false];
                        nCycle = floor(obj.SineDuration * fList(ff));
                        for chIdx = 1:obj.NChannel
                            [controlWfl{chIdx},targetWfl,isExact(chIdx)] = obj.predictKpMod(...
                                chIdx,...
                                V0(vv),...
                                fList(ff),...
                                alphaList(aa),...
                                obj.Beta,...
                                nCycle,...
                                laserPower(chIdx),...
                                ~obj.IsGuessUsingOldData,...
                                0);
                            targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                        end
                        if obj.IsGuessUsingOldData && any(~isExact)
                            for chIdx = 1:obj.NChannel
                                [controlWfl{chIdx},targetWfl,~] = obj.predictKpMod(...
                                    chIdx,...
                                    V0(vv),...
                                    fList(ff),...
                                    alphaList(aa),...
                                    obj.Beta,...
                                    nCycle,...
                                    laserPower(chIdx),...
                                    true,...
                                    0);
                                targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                            end
                        end
                        % if obj.IsGuessUsingOldData && all(isExact)
                        %     nIter = round(nIter/5);
                        % end

                        %% Perform training
                        errorHistory = cell(1,obj.NChannel);
                        isConverged = zeros(1,obj.NChannel);
                        % (NEW) best measured shot per channel: its waveform and scope trace are what get saved
                        bestErr = inf(1,obj.NChannel);
                        bestIter = zeros(1,obj.NChannel);
                        bestControlWfl = controlWfl;
                        bestTrace = cell(1,obj.NChannel);
                        
                        for kk = 1:nIter
                            if all(isConverged)
                                break
                            end
                            obj.sendAndRead(controlWfl)
                            % controlWfl = cell(1,2);
                            for chIdx = 1:obj.NChannel 
                                %% Stop if converged
                                if isConverged(chIdx)
                                    continue
                                end

                                %% Update P gain
                                if kk > 3 ...
                                        && errorHistory{chIdx}(kk-1) - errorHistory{chIdx}(kk-2) > 0 ...
                                        && errorHistory{chIdx}(kk-2) - errorHistory{chIdx}(kk-3) > 0
                                    P(chIdx) = P(chIdx) * 0.8;
                                end

                                %% Update control voltage from error signal
                                tList = targetWf{chIdx}.StartTime : targetWf{chIdx}.TimeStep : targetWf{chIdx}.EndTime;
                                [controlMl,targetMl,scopeMl] = obj.processData(chIdx,targetWf{chIdx},laserPower(chIdx),false,false,false);
                                scopeMlRaw = scopeMl;                      % (NEW) unfiltered, for the saved trace
                                scopeMl = obj.filterScope(scopeMl,awgSr);  % (NEW) optional low-pass (IsFilterError) before error and update
                                controlMl = obj.mlWf2realWf(controlMl);
                                errorHistory{chIdx}(kk) = obj.computeErrorRaw(...
                                    scopeMl(ignoredPoints+1:end - ignoredPoints),...
                                    targetMl(ignoredPoints+1:end - ignoredPoints),...
                                    obj.realScope2MlScope(chIdx,targetWf{chIdx}.Offset,laserPower(chIdx))+1);
                                if errorHistory{chIdx}(kk) < bestErr(chIdx)    % (NEW) remember the best measured shot
                                    bestErr(chIdx) = errorHistory{chIdx}(kk);
                                    bestIter(chIdx) = kk;
                                    bestControlWfl{chIdx} = controlWfl{chIdx}; % the waveform just measured
                                    bestTrace{chIdx} = obj.mlScope2realScope(chIdx,scopeMlRaw,laserPower(chIdx));
                                end
                                if kk == 1 && obj.IsAdaptiveGain   % (NEW) gain from this point's measured response
                                    gEst(chIdx) = obj.responseAtFrequency(controlMl,scopeMl,tList,fList(ff),ignoredPoints);
                                    if isfinite(gEst(chIdx)) && gEst(chIdx) > 0
                                        P(chIdx) = min(max(obj.AdaptiveGainTarget / gEst(chIdx), ...
                                            obj.AdaptiveGainLimits(1)), obj.AdaptiveGainLimits(end));
                                    end
                                    pAdapt(chIdx) = P(chIdx);
                                end
                                controlMl = controlMl + P(chIdx) * (targetMl - scopeMl);
                                controlMl = lowpass(controlMl, lowPassFreq, awgSr);
                                controlMl = max(min(controlMl, obj.VoltageRange(2)), obj.VoltageRange(1));
                                controlMl = obj.periodicEdgeFill(controlMl, fList(ff), awgSr); % (NEW) edges = periodic interior
                                controlWf = InterpolatedWaveform(duration = targetWf{chIdx}.Duration,samplingRate=awgSr);
                                controlWf.TimeData = tList;
                                controlWf.SampleData = controlMl;
                                controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);

                                %% Visualization
                                if obj.isPlotIteration(kk) % (NEW) PlotEvery
                                    obj.selectFigure(3523+chIdx); % (NEW) select without raising the window
                                    subplot(2,1,1);
                                    plot(tList*1e6, obj.mlScope2realScope(chIdx,targetMl,laserPower(chIdx)), 'k--', 'LineWidth', 1.5); hold on;
                                    plot(tList*1e6, obj.mlScope2realScope(chIdx,scopeMl,laserPower(chIdx)), 'r', 'LineWidth', 1);
                                    xe = tList([ignoredPoints+1, end-ignoredPoints])*1e6; yl = ylim; % (NEW) error window
                                    plot([xe(1) xe(1) NaN xe(2) xe(2)], [yl NaN yl], 'k:', 'HandleVisibility', 'off'); hold off;
                                    title(sprintf(['KP',num2str(chIdx),', Iteration %d: Target vs Measured Output'], kk));
                                    xlabel('Time (us)'); ylabel('Voltage (V)');
                                    legend('Target', 'Measured');

                                    subplot(2,1,2);
                                    semilogy(1:kk, errorHistory{chIdx}(1:kk), '-o', 'LineWidth', 1.5);
                                    title('RMS Error Convergence');
                                    xlabel('Iteration'); ylabel('Normalized RMS Error');
                                    grid on;

                                    drawnow ;
                                end

                                %% Check if this channel is converged
                                if errorHistory{chIdx}(kk) < eth0
                                    isConverged(chIdx) = 1;
                                end
                                if kk >= 10
                                    histError = errorHistory{chIdx}(end-9:end);
                                    if std(histError) / mean(histError) < 0.1 || std(histError) < eth0/3
                                        isConverged(chIdx) = 1;
                                    end
                                end
                                if kk - bestIter(chIdx) >= obj.NPatience   % (NEW) noise floor: no new best for NPatience shots
                                    isConverged(chIdx) = 1;
                                end
                            end
                        end
                        %% (NEW) Beam timing record for this training point
                        % Scope alignment delays the ILC used for each channel. The trained
                        % light follows its target delayed by exactly this amount, so the
                        % KP1-KP2 difference is the timing mismatch predictKpMod removes later.
                        scopeSr = obj.Scope.SamplingRate;
                        nAlign = zeros(1,obj.NChannel);
                        for chIdx = 1:obj.NChannel
                            nAlign(chIdx) = obj.alignDelaySamples(chIdx,targetWf{chIdx},scopeSr);
                        end
                        beamTiming = NaN; % KP1-KP2 timing measured on the raw scope traces of the last shot
                        try
                            beamTiming = obj.measureBeamTiming(fList(ff),nAlign,...
                                round(targetWf{1}.Duration * scopeSr),[targetWf{1}.Phase,targetWf{2}.Phase]);
                        catch
                        end
                        obj.printBeamTiming(fList(ff),beamTiming,nAlign/scopeSr)

                        %% Update dataset
                        for chIdx = 1:obj.NChannel
                            runIdx = numel(obj.Dataset(chIdx).KpParameter) + 1;
                            if isExact(chIdx)
                                [~,~,runIdx] = obj.findKpModData(chIdx,V0(vv),fList(ff),alphaList(aa),obj.Beta);
                            end
                            obj.Dataset(chIdx).KpParameter{runIdx} = [V0(vv);fList(ff);alphaList(aa);obj.Beta];
                            obj.Dataset(chIdx).Y{runIdx} = bestControlWfl{chIdx}.Sample; % (NEW) best measured shot
                            % obj.Dataset(chIdx).XTarget{obj.RunIdx} = targetWf{chIdx}.Sample;
                            obj.Error(chIdx,runIdx) = bestErr(chIdx);

                            % (NEW) when/how this waveform was trained (used for the beam-timing
                            % shift and for the lookup warning in predictKp)
                            info = obj.makeTrainInfo(bestErr(chIdx));
                            info.BestIteration = bestIter(chIdx);
                            info.NIterations = numel(errorHistory{chIdx});
                            info.IsFilterError = obj.IsFilterError;
                            info.AlignDelay = nAlign / scopeSr;       % [s], both channels
                            info.BeamTimingMeasured = beamTiming;      % [s], KP1 - KP2
                            info.TargetPhase = targetWf{chIdx}.Phase;  % phase the ILC trained to
                            if obj.IsSaveErrorHistory
                                info.ErrorHistory = errorHistory{chIdx}; % (NEW) error per iteration, for gain analysis
                            end
                            info.EdgeTime = obj.EdgeTime;
                            info.GainP = pAdapt(chIdx);         % (NEW) ILC gain used (after the first shot)
                            info.GainResponse = gEst(chIdx);    % (NEW) measured response g [ML/V], NaN if fixed gain
                            obj.setDatasetCell(chIdx,"KpTrainInfo",runIdx,info);

                            disp("KP" + chIdx + ", V0 = " + V0(vv) +" Er, f = " + fList(ff)/1e6 + " MHz, alpha = " + alphaList(aa))
                            disp("error: " + bestErr(chIdx) + " (best, iteration " + bestIter(chIdx) + " of " + numel(errorHistory{chIdx}) + ")" ...
                                + sprintf(", gain P = %.2f", pAdapt(chIdx)) + obj.ifGain(gEst(chIdx)))

                            %Add saving of last known waveform for
                            %evaluating error
                            if isfield(obj.Dataset(chIdx), 'KpParameterResults')
                                numelements=numel(obj.Dataset(chIdx).KpParameterResults) ;
                            else 
                                numelements=0;
                            end

                            runIdx2 = numelements+1;
                            if runIdx2>1
                                [ind, isExact2]=obj.findDatasetIndex(chIdx, 'KpParameterResults', [V0(vv);fList(ff);alphaList(aa);obj.Beta]);
                                if isExact2
                                    runIdx2=ind;
                                end
                            end

                            obj.Dataset(chIdx).KpParameterResults{runIdx2}=[V0(vv);fList(ff);alphaList(aa);obj.Beta];
                            obj.Dataset(chIdx).KpResults{runIdx2}=bestTrace{chIdx}; %Saves scope trace of the saved (best) waveform
                            obj.Dataset(chIdx).KpResultsTimeList{runIdx2}=tList;
                            

                        end
                        obj.RunIdx = runIdx + 1;
                        % (NEW) progress callback; stop here if a stop after this grid point was requested
                        s = struct('Stage',"mod",'V0',V0(vv),'Alpha',alphaList(aa),'F',fList(ff),'Error',bestErr);
                        if obj.afterTrainingPoint(s)
                            isStopAll = true;
                            break
                        end
                    end
                    if isStopAll, break, end
                end
                if isStopAll, break, end
            end
            obj.saveObj
            obj.setHardware
            fprintf("Mod training took %.1f min\n", toc(tStart)/60)
        end

        function getKpRampData(obj,V0, lowPassFreq, isPhaseFree, itercts)
            if nargin<3
                lowPassFreq=1e3;
                sliderCt=1e4;
            else
                awgSr = obj.SamplingRateRamp;
                sliderCt=ceil(awgSr/lowPassFreq);
            end
            if nargin<4
                isPhaseFree=0;
            end
            if nargin<5
                itercts=50;
            end

            

            disp('ILC: gathering control voltage data for KP Ramp...')
            tStart = tic; % own stopwatch: plain tic/toc is shared and gets restarted by other code (e.g. instrument drivers)
            obj.IsTraining = true;
            %% Set parameters
            obj.setScopeRamp
            obj.setScopeRamp
            nGrid = obj.NGrid;
            laserPower = obj.measureLaserPower;
            rampCalib = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                rampCalib{chIdx} = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            end
            ignoredPoints = obj.NIgnoredSample;
            
            awgSr = obj.SamplingRateRamp;
            obj.MainAwg.SamplingRate = [awgSr,awgSr];
            obj.MainAwg.set
            ignoredPoints = round(ignoredPoints * awgSr / obj.SamplingRateMl);

            %% Training parameters
            nIter0 = itercts;        % How many times to update the waveform
            P = [0.6,0.6];
            eth0 = obj.ErrorThreshold;

            %% Main loop
            isStopAll = false; % (NEW) set when a stop after the current grid point was requested
            for vv = 1:numel(V0)
                V0Target = obj.getInitialDepthTarget(V0(vv));
                
                if obj.IsOverride
                    alphaList=obj.AlphaListOverride;
                else
                    alphaList = linspace(2*V0Target/V0(vv)/obj.Beta,obj.AlphaMaximum,nGrid);
                end
                nAlphaCount=length(alphaList);
                targetDepth = obj.getInitialDepthTarget(V0(vv));
                for aa = 1:nAlphaCount
                    obj.setScopeRangeKp(V0(vv),alphaList(aa))
                        %% Update training parameters
                        % if alphaList(aa) <= 6
                        %     nIter = nIter0 * 2;
                        % else
                        %     nIter = nIter0;
                        % end
                        nIter = nIter0;
                        eth = eth0; %#ok<NASGU> (semicolon added: no more 'eth = ...' printout)
                        % lowPassFreq = 1e3;

                        %% Prepare target and initial control waveform guess
                        targetWf = cell(1,2);
                        controlWfl = cell(1,2);
                        isExact = [false,false];
                        for chIdx = 1:obj.NChannel
                            [controlWfl{chIdx},targetWfl,isExact(chIdx)] = obj.predictKpRamp(...
                                chIdx,...
                                V0(vv),...
                                alphaList(aa),...
                                obj.Beta,...
                                laserPower(chIdx),...
                                ~obj.IsGuessUsingOldData);
                            targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                        end
                        if obj.IsGuessUsingOldData && any(~isExact)
                            for chIdx = 1:obj.NChannel
                                [controlWfl{chIdx},targetWfl,~] = obj.predictKpRamp(...
                                    chIdx,...
                                    V0(vv),...
                                    alphaList(aa),...
                                    obj.Beta,...
                                    laserPower(chIdx),...
                                    true);
                                targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                            end
                        end

                        %% Perform training
                        errorHistory = cell(1,obj.NChannel);
                        isConverged = zeros(1,obj.NChannel);
                        for kk = 1:nIter
                            if all(isConverged)
                                break
                            end
                            
                            obj.sendAndRead(controlWfl,0.5)
                            % pause(10e-3);
                            % controlWfl = cell(1,2);
                            for chIdx = 1:obj.NChannel 
                                %% Stop if converged
                                if isConverged(chIdx)
                                    continue
                                end

                                %% Update P gain
                                if kk > 3 ...
                                        && errorHistory{chIdx}(kk-1) - errorHistory{chIdx}(kk-2) > 0 ...
                                        && errorHistory{chIdx}(kk-2) - errorHistory{chIdx}(kk-3) > 0
                                    P(chIdx) = P(chIdx) * 0.8;
                                end

                                %% Update control voltage from error signal
                                tList = targetWf{chIdx}.StartTime : targetWf{chIdx}.TimeStep : targetWf{chIdx}.EndTime;
                                
                                [controlMl,targetMl,scopeMl] = obj.processData(chIdx,targetWf{chIdx},laserPower(chIdx),false,false,false);
                                controlMl = obj.mlWf2realWf(controlMl);
                                errorHistory{chIdx}(kk) = obj.computeErrorRaw(...
                                    scopeMl(ignoredPoints+1:end - ignoredPoints),...
                                    targetMl(ignoredPoints+1:end - ignoredPoints),...
                                    obj.realScope2MlScope(chIdx,targetWf{chIdx}.StopValue/2,laserPower(chIdx))+1);
                                controlMl = controlMl + P(chIdx) * (targetMl - scopeMl);   
                                controlMl = max(min(controlMl, obj.VoltageRange(2)), obj.VoltageRange(1));
                                if isPhaseFree
                                    [b,a] = butter(4, lowPassFreq/(awgSr/2), 'low');
                                    controlMl = filtfilt(b,a,controlMl);
                                else
                                    controlMl = lowpass(controlMl, lowPassFreq, awgSr);
                                end
                                controlMl = movmean(controlMl,sliderCt);
                                controlWf = InterpolatedWaveform(duration = targetWf{chIdx}.Duration,samplingRate=awgSr);
                                controlWf.TimeData = tList;
                                controlWf.SampleData = controlMl;
                                controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);

                                %% Visualization
                                if obj.isPlotIteration(kk) % (NEW) PlotEvery
                                    obj.selectFigure(3523+chIdx); % (NEW) select without raising the window
                                    subplot(2,1,1);
                                    plot(tList*1e3, obj.mlScope2realScope(chIdx,targetMl,laserPower(chIdx)), 'k--', 'LineWidth', 1.5); hold on;
                                    plot(tList*1e3, obj.mlScope2realScope(chIdx,scopeMl,laserPower(chIdx)), 'r', 'LineWidth', 1); hold off;
                                    title(sprintf(['KP',num2str(chIdx),', Iteration %d: Target vs Measured Output'], kk));
                                    xlabel('Time (ms)'); ylabel('Voltage (V)');
                                    legend('Target', 'Measured');

                                    subplot(2,1,2);
                                    semilogy(1:kk, errorHistory{chIdx}(1:kk), '-o', 'LineWidth', 1.5);
                                    title('RMS Error Convergence');
                                    xlabel('Iteration'); ylabel('Normalized RMS Error');
                                    grid on;

                                    drawnow ;
                                end

                                %% Check if this channel is converged
                                if errorHistory{chIdx}(kk) < eth0
                                    isConverged(chIdx) = 1;
                                end
                                if kk >= 10
                                    histError = errorHistory{chIdx}(end-9:end);
                                    if  std(histError) < eth0/3 || std(histError) / mean(histError) < 0.1 
                                        isConverged(chIdx) = 1;
                                    end
                                end
                            end
                        end
                        %% Update dataset
                        for chIdx = 1:obj.NChannel
                            runIdx = numel(obj.Dataset(chIdx).KpRampParameter) + 1;
                            % (NEW) Overwrite an existing entry with exactly this key instead of
                            % appending a duplicate (isExact from predictKpRamp is only set when
                            % IsGuessUsingOldData = true). If the lookup fails, append as before.
                            if ~isempty(obj.Dataset(chIdx).KpRampParameter)
                                try
                                    [~,isExactSaved,idxSaved] = obj.findKpRampData(chIdx,V0(vv),alphaList(aa),obj.Beta,obj.IsInverted,targetDepth, obj.RampTime);
                                    if isExactSaved
                                        runIdx = idxSaved;
                                    end
                                catch
                                end
                            end
                            obj.Dataset(chIdx).KpRampParameter{runIdx} = [V0(vv);alphaList(aa);obj.Beta;obj.IsInverted;targetDepth;obj.RampTime];
                            obj.Dataset(chIdx).YRamp{runIdx} = resample(controlWfl{chIdx}.Sample,obj.SamplingRateRampSave,awgSr);
                            % obj.Dataset(chIdx).XTarget{obj.RunIdx} = targetWf{chIdx}.Sample;
                            obj.Error(chIdx,runIdx) = errorHistory{chIdx}(end);
                            obj.setDatasetCell(chIdx,"KpRampTrainInfo",runIdx,obj.makeTrainInfo(errorHistory{chIdx}(end))); % (NEW) timestamp etc.

                            disp("KP" + chIdx + ", V0 = " + V0(vv) +" Er, " + " alpha = " + alphaList(aa))
                            disp("error: " + errorHistory{chIdx}(end))
                        end
                        obj.RunIdx = runIdx + 1;
                        % (NEW) progress callback; stop here if a stop after this grid point was requested
                        s = struct('Stage',"ramp",'V0',V0(vv),'Alpha',alphaList(aa),'F',NaN, ...
                            'Error',cellfun(@(e) e(end),errorHistory));
                        if obj.afterTrainingPoint(s)
                            isStopAll = true;
                            break
                        end
                end
                if isStopAll, break, end
            end
            obj.IsTraining = false;
            obj.saveObj
            obj.setHardware
            fprintf("Ramp training took %.1f min\n", toc(tStart)/60)
        end

        function getFourierData(obj)
            %% Generate target waveform parameters
            nGrid = obj.NGrid;
            ampMaxActual = obj.AmplitudeMaximum * 0.88;
            fList = linspace(obj.FrequencyRange(1),obj.FrequencyRange(2),nGrid);
            % fList = linspace(obj.FrequencyRange(2),obj.FrequencyRange(2),1);
            ignoredPoints = obj.NIgnoredSample;
            scopeSr = obj.SamplingRateScope;
            awgSr = obj.SamplingRateAwg;
            mlSr = obj.SamplingRateMl;
            offsetList = cell(1,obj.NChannel);
            rampCalib = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                offsetList{chIdx} = linspace(0.02,obj.AmplitudeMaximum(chIdx)/2,nGrid);
                % offsetList{chIdx} = linspace(ampMaxActual(chIdx)/2,ampMaxActual(chIdx)/2,1);
                rampCalib{chIdx} = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            end
            obj.setScopeSine

            %% Training parameters
            nIter = 50;        % How many times to update the waveform
            PRange = [0.3,0.6];        % The "Proportional" gain (usually 0.3 to 0.8)
            PFunc = @(f) (-tanh(2 * (f-100e3)/(1.2e6-100e3)) + 1) * range(PRange) + PRange(1);
            lowPass = 10e6;
            nHarmonics = 5; % Up to 5th harmonic

            %% Main loop
            for ff = 1:numel(fList)
                P = PFunc(fList(ff));
                for oo = 1:numel(offsetList{1})
                    ampList = cell(1,obj.NChannel);
                    for chIdx = 1:obj.NChannel
                        maxAmp = min([offsetList{chIdx}(oo),ampMaxActual(chIdx) - offsetList{chIdx}(oo)]);
                        ampList{chIdx} = linspace(0.01,maxAmp,nGrid) * obj.Beta * 2;
                    end
                    for aa = 1:numel(ampList{1})
                        % Guess the control waveform from DC
                        % calibration
                        targetWf = cell(1,obj.NChannel);
                        controlWfl = cell(1,2);
                        for chIdx = 1:obj.NChannel
                            [controlWfl{chIdx},targetWf{chIdx}] = obj.guessFromDc(...
                                fList(ff),...
                                ampList{chIdx}(aa),...
                                offsetList{chIdx}(oo),...
                                rampCalib{chIdx},0);
                        end

                        errorHistory = cell(1,obj.NChannel);
                        laserPower = 1;
                        tList = targetWf{1}.StartTime : targetWf{1}.TimeStep : targetWf{1}.EndTime;
                        for kk = 1:nIter
                            % Feedback control

                            obj.sendAndRead(controlWfl)
                            controlWfl = cell(1,2);
                            for chIdx = 1:obj.NChannel
                                delay = obj.DelayFunc{chIdx}(fList(ff));
                                scopeRaw = obj.Scope.Sample(chIdx,:);
                                awgRaw = obj.MainAwg.WaveformList{chIdx}.Sample;
                                scopeAligned = scopeRaw(delay+1:end);
                                scopeMl = resample(scopeAligned, mlSr, scopeSr);
                                awgMl   = resample(awgRaw, mlSr, awgSr);

                                minLen = min(length(scopeMl), length(awgMl));
                                scopeMl = scopeMl(1:minLen);
                                awgMl = awgMl(1:minLen);
                                scopeMl = obj.realScope2MlScope(chIdx,scopeMl,laserPower);
                                targetMl = resample(targetWf{chIdx}.Sample, mlSr, awgSr);
                                targetMl = targetMl(1:minLen);
                                targetMl = obj.realScope2MlScope(chIdx,targetMl,laserPower);

                                errorCurrent = targetMl - scopeMl;
                                errorHistory{chIdx}(kk) = rms(errorCurrent(ignoredPoints+1:end - ignoredPoints)) ./...
                                    (obj.realScope2MlScope(chIdx,offsetList{chIdx}(oo),laserPower)+1);
                                awgMl = awgMl + P * errorCurrent;
                                awgMl = lowpass(awgMl, lowPass, awgSr);
                                awgMl = max(min(awgMl, obj.VoltageRange(2)), obj.VoltageRange(1));
                                controlWf = InterpolatedWaveform(duration = obj.SineDuration,samplingRate=awgSr);
                                controlWf.TimeData = tList;
                                controlWf.SampleData = awgMl;
                                controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);


                                % --- Visualization ---
                                figure(3523+chIdx)
                                subplot(2,1,1);
                                plot(tList*1e6, obj.mlScope2realScope(chIdx,targetMl,laserPower), 'k--', 'LineWidth', 1.5); hold on;
                                plot(tList*1e6, obj.mlScope2realScope(chIdx,scopeMl,laserPower), 'r', 'LineWidth', 1); hold off;
                                title(sprintf('Iteration %d: Target vs Measured Output', kk));
                                xlabel('Time (us)'); ylabel('Voltage (V)');
                                legend('Target', 'Measured');

                                subplot(2,1,2);
                                plot(1:kk, errorHistory{chIdx}(1:kk), '-o', 'LineWidth', 1.5);
                                title('RMS Error Convergence');
                                xlabel('Iteration'); ylabel('Normalized RMS Error');
                                grid on;

                                drawnow ;


                            end
                        end
                        % Extract Fourier Coefficients for the MLP Dataset
                        % Now that we have the perfect input waveform (u_current), extract
                        % its fundamental and harmonic components using dot products.


                        omega = 2 * pi * fList(ff);
                        T = 1/fList(ff);
                        tList = tList(ignoredPoints+1:end-ignoredPoints);
                        tTotal = tList(end) - tList(1);
                        nT = floor(tTotal/T);
                        tIdx = tList <= (nT * T + tList(1));
                        tList = tList(tIdx);
                        for chIdx = 1:obj.NChannel
                            abCoeffs = zeros(2*nHarmonics,1);
                            u_current = controlWfl{chIdx}.Sample;
                            u_current = u_current(ignoredPoints+1:end-ignoredPoints);
                            u_current = u_current(tIdx);
                            a0 = mean(u_current); % DC offset
                            for n = 1:nHarmonics

                                % Dot product with cosine (for 'a' coefficients)
                                an = (2/length(tList)) * sum(u_current .* cos(n * omega * tList));
                                % Dot product with sine (for 'b' coefficients)
                                bn = (2/length(tList)) * sum(u_current .* sin(n * omega * tList));

                                abCoeffs(2*n - 1) = an;
                                abCoeffs(2*n) = bn;
                            end
                            obj.Dataset(chIdx).X{obj.RunIdx} = [fList(ff);ampList{chIdx}(aa);offsetList{chIdx}(oo)];
                            obj.Dataset(chIdx).Y{obj.RunIdx} = [a0;abCoeffs];
                            obj.Error(chIdx,obj.RunIdx) = errorHistory{chIdx}(end);

                            disp("KP" + chIdx +", f = " + fList(ff)/1e6 + " MHz, amp =  " + ampList{chIdx}(aa) + ", offset = " + offsetList{chIdx}(oo))
                            disp("error: "+errorHistory{chIdx}(end))
                        end
                        obj.RunIdx = obj.RunIdx + 1;
                    end
                end
            end
        end

        function getAmpModChirpData(obj)
            nOffset = obj.NOffset;
            voltageRange = obj.VoltageRange;
            awgSr = obj.SamplingRateAwg;
            duration = obj.ChirpDuration;
            offsetList = linspace(voltageRange(1) + 0.5, voltageRange(2) - 0.1,nOffset);
            laserPower = obj.measureLaserPower;
            for jj = 1:nOffset
                disp("Gathering initial amp-mod seed data run" +jj + "...");
                pause(0.4)
                amp = min(abs(offsetList(jj)-voltageRange)) * 2;
                %% Generate a broad chirp to teach basic physics
                wflAM = WaveformList("AM",samplingRate=awgSr,waveformOrigin={...
                    SineWave(...
                    amplitude=amp,...
                    offset = amp/2,...
                    frequency=5e3,...
                    duration=duration)...
                    });
                wflFM = WaveformList("FM",samplingRate=awgSr,waveformOrigin={...
                    LinearRamp(...
                    startValue=obj.FrequencyRange(1),...
                    stopValue=obj.FrequencyRange(2),...
                    duration=duration,...
                    rampTime=duration)...
                    });

                wf = SineWaveModulated( ...
                    duration = duration, ...
                    amplitude= 0, ...
                    frequency=0.1, ...
                    offset   = offsetList(jj), ...
                    samplingRate = awgSr, ...
                    amplitudeModulation=wflAM,...
                    frequencyModulation=wflFM...
                    );
                wfl = WaveformList("chirp",waveformOrigin = {wf},samplingRate=awgSr);

                %% Execute hardware functions
                obj.sendAndRead({wfl,wfl});

                %% Align time delay, downsample, and store
                for chIdx = 1:obj.NChannel
                    obj.processData(chIdx,[],laserPower(chIdx),false);
                end
                obj.RunIdx = obj.RunIdx + 1;
            end
        end

        function pretrain(obj)
            switch obj.Method
                case "LSTM"
                    %% LSTM
                    if obj.IsIncludeAmpOffset
                        numFeatures = 3;     % 1 Channel (Target Optical Amplitude)
                    else
                        numFeatures = 1;
                    end
                    numResponses = 1;    % 1 Channel (Required AWG Voltage)
                    numHiddenUnits = 50; % Number of LSTM memory cells

                    obj.NetworkLayers = [ ...
                        sequenceInputLayer(numFeatures)
                        lstmLayer(numHiddenUnits, 'OutputMode', 'sequence')
                        fullyConnectedLayer(numResponses)
                        tanhLayer
                        regressionLayer];

                    % Keep epochs low because we continuously re-train in the loop
                    obj.NetworkOptions = trainingOptions('adam', ...
                        'MaxEpochs', 25, ...
                        'GradientThreshold', 1, ...
                        'InitialLearnRate', 0.005, ...
                        'Verbose', 0, ...
                        'Plots', 'training-progress',...
                        'ExecutionEnvironment','cpu',...
                        'MiniBatchSize',12);
                    if ~obj.IsCpu
                        obj.NetworkOptions.ExecutionEnvironment = 'gpu';
                    end
                case "NARX"
                    %% NARX
                    delaySecond = 2e-6; % Look at the last xxxus of the AWG commands and Scope
                    hiddenUnits = 15;      % NARX is highly efficient; 15-20 units is usually plenty
                    delay = 1:round(delaySecond * obj.SamplingRateMl);
                    for chIdx = 1:obj.NChannel
                        obj.Network{chIdx} = narxnet(delay, delay, hiddenUnits, 'open', 'trainbr');
                        obj.Network{chIdx}.trainParam.showWindow = true; % Keep true to watch the rapid convergence
                        obj.Network{chIdx}.trainParam.epochs = 50;       % trainlm converges much faster than Adam
                        obj.Network{chIdx}.trainParam.min_grad = 1e-7;   % Prevent early stopping
                    end
                case "MLP"
                    %% MLP
                    hiddenLayerSizes = [16 8];
                    for chIdx = 1:obj.NChannel
                        obj.Network{chIdx} = fitnet(hiddenLayerSizes);

                        % Optional: Setup division of data for training, validation, testing
                        obj.Network{chIdx}.divideParam.trainRatio = 70/100;
                        obj.Network{chIdx}.divideParam.valRatio = 15/100;
                        obj.Network{chIdx}.divideParam.testRatio = 15/100;
                    end
            end

            disp('Training initial baseline model...');
            obj.updateNetwork
        end

        function train(obj)
            disp('Starting closed-loop optimization with periodicity constraints...');
            maxAmp = obj.AmplitudeMaximum;
            beta = obj.Beta;
            awgSr = obj.SamplingRateAwg;
            duration = obj.SineDuration;
            obj.ConsecutiveGood = 0;
            obj.setScopeSine

            for iter = obj.IterationIdx:obj.NIteration
                fprintf('\n--- Iteration %d / %d ---\n', iter, obj.NIteration);

                for b = 1:obj.NBatch
                    wfl = cell(1,2);
                    targetWf = {};
                    laserPower = obj.measureLaserPower;
                    for chIdx = 1:obj.NChannel
                        %% Generate a random target optical sine wave
                        targetFreq = randi(obj.FrequencyRange); % 100 kHz to 1.5 MHz
                        targetOffset = max(rand() * maxAmp(chIdx) / 2, maxAmp(chIdx)/30) + obj.Offset(chIdx);    % Ensure signal stays positive
                        targetAmp = min(0.01 + (maxAmp(chIdx) * rand()),targetOffset * 2) * beta;   % Scale to your expected PD voltage

                        targetWf{chIdx} = SineWave(...
                            frequency=targetFreq,...
                            amplitude=targetAmp,...
                            offset=targetOffset,...
                            samplingRate=awgSr,...
                            duration=duration,...
                            phase = 3 * pi / 2 ...
                            );
                        awgWf = obj.predictAwg(chIdx,targetWf{chIdx},laserPower(chIdx));
                        wfl{chIdx} = WaveformList("1",waveformOrigin={awgWf},samplingRate=awgSr);

                        % % c. PHYSICS CONSTRAINT 2: Enforce Strict Periodicity
                        % samples_per_period = round(scopeSr / targetFreq1);
                        %
                        % % Extract one period from the steady-state portion (skip first 20%)
                        % steady_start = max(1, round(0.2 * length(predictedAwg)));
                        % one_period = predictedAwg(steady_start : (steady_start + samples_per_period - 1));
                        %
                        % % Tile (repeat) it to fill the expected duration
                        % num_repeats = ceil(length(ideal_scope_target) / samples_per_period);
                        % periodic_awg_ml = repmat(one_period, 1, num_repeats);
                        % periodic_awg_ml = periodic_awg_ml(1:length(ideal_scope_target));

                        % d. Upsample and Execute on Hardware
                        % predicted_awg_hw = resample(periodic_awg_ml, awgSr, scopeSr);
                    end

                    %% Send waveform and process
                    pause(1)
                    obj.sendAndRead(wfl)
                    for chIdx = 1:obj.NChannel
                        obj.processData(chIdx,targetWf,laserPower(chIdx),false);
                    end
                    obj.RunIdx = obj.RunIdx + 1;
                end
                obj.IterationIdx = obj.IterationIdx + 1;
                %% Convergence Check
                obj.computeError(iter)
                obj.plotTrainingProgress
                obj.plotLaserPower
                for chIdx = 1:obj.NChannel
                    fprintf("KP" + chIdx + ": average normalized RMSE for Batch %d: %.4f \n", iter, obj.BatchError(chIdx,iter));
                end
                if obj.IsNormalizeError
                    th = obj.ErrorThreshold;
                    th = [th;th];
                else
                    th = obj.ErrorThreshold .* obj.AmplitudeMaximum / 2;
                    th = th.';
                end
                if all(obj.BatchError(:,iter) < th(1:obj.NChannel))
                    obj.ConsecutiveGood = obj.ConsecutiveGood + 1;
                    if obj.ConsecutiveGood >= 3
                        disp('Network has converged to the error threshold! Stopping.');
                        obj.saveNetwork
                        break; % Exit loop
                    end
                else
                    obj.ConsecutiveGood = 0; % Reset counter if error spikes
                end

                %% Re-train the network on the expanded, constrained dataset
                disp('Updating network with new hardware reality...');
                obj.updateNetwork
            end
        end

        function kpTest(obj,V0,isDc)
            arguments
                obj
                V0
                isDc = false
            end
            obj.setScopeSine
            laserPower = obj.measureLaserPower;
            %% Get KD data
            load('LatticeCalib.mat','KP1Depth2Pd','KP2Depth2Pd')
            k(1) = 1/(KP1Depth2Pd(1)-KP1Depth2Pd(0));
            off(1) = KP1Depth2Pd(0);
            k(2) = 1/(KP2Depth2Pd(1)-KP2Depth2Pd(0));
            off(2) = KP2Depth2Pd(0);

            %% Get the harmonic frequency
            atom = getAtom("Lithium7");
            laser = Laser(wavelength = 1064e-9,power = 1);
            ol = OpticalLattice(atom,laser);
            ol.DepthSpec = V0 * ol.RecoilEnergy;
            f0 = ol.HarmonicFrequency;

            %% Scan parameters
            nGrid = obj.NGrid;
            V0Target = obj.getInitialDepthTarget(V0);
            

            if obj.IsOverride
                alphaList=obj.AlphaListOverride;
                fList=obj.FrequencyListOverride;
            else
                alphaList = linspace(2*V0Target/V0/obj.Beta,obj.AlphaMaximum,nGrid);
                fList = linspace(obj.FrequencyRange(1),obj.FrequencyRange(2),nGrid);
            end

            nAlphaCount=length(alphaList);
            nFreqCount=length(fList);
            
            %% Output parameters
            errorList = zeros(nFreqCount,nAlphaCount,obj.NChannel);
            tRange = [0.3,0.8]*1e-4;
            V0Measured = zeros(nFreqCount,nAlphaCount);
            modDepthMeasured = zeros(2,nFreqCount,nAlphaCount);
            phaseDiffMeasured = zeros(nFreqCount,nAlphaCount);

            for aa = 1:nAlphaCount
                obj.setScopeRangeKp(V0,alphaList(aa))
                for ff = 1:nFreqCount
                    %% Get data
                    controlWfl = cell(1,2);
                    targetWfl = cell(1,2);
                    nCycle = floor(obj.SineDuration * fList(ff));
                    for chIdx = 1:obj.NChannel
                        [controlWfl{chIdx},targetWfl{chIdx}] = obj.predictKpMod(chIdx,V0,fList(ff),alphaList(aa),obj.Beta,nCycle,laserPower(chIdx),isDc);
                    end
                    obj.sendAndRead(controlWfl)

                    t = obj.Scope.TimeList;
                    fs = 1/(t(2) - t(1));
                    idx = t>=tRange(1) & t<=tRange(2);
                    t = t(idx);
                    f = fList(ff);
                    V = zeros(1,2);
                    phase = zeros(1,2);
                    alpha = alphaList(aa);
                    beta = obj.Beta;

                    %% Analysis
                    for chIdx = 1:obj.NChannel
                        % RMS
                        [~,targetMl,scopeMl] = obj.processData(chIdx,targetWfl{chIdx}.WaveformOrigin{1},laserPower(chIdx),false,false);
                        scopeMl = obj.mlScope2realScope(chIdx,scopeMl,laserPower(chIdx));
                        targetMl = obj.mlScope2realScope(chIdx,targetMl,laserPower(chIdx));
                        offset = mean(targetMl);
                        errorList(ff,aa,chIdx) = obj.computeErrorRaw(scopeMl,targetMl,offset);

                        % Sine fit
                        s = obj.Scope.Sample(chIdx,idx);
                        basis = [sin(2*pi*f*t.'), cos(2*pi*f*t.')];
                        coeffs = basis \ s.';
                        guessPhase = wrapTo2Pi(atan2(coeffs(2), coeffs(1)));

                        fd = SineFit1D([t.',s.']);
                        fd.IsOverride = true;
                        fd.setDefaultOverride;
                        fd.StartPointOverride(2) = f;
                        fd.LowerOverride(2) = f;
                        fd.UpperOverride(2) = f;
                        fd.StartPointOverride(3) = guessPhase;
                        fd.do;
                        V(chIdx) = k(chIdx) * (fd.Coefficient(4) - off(chIdx));
                        phase(chIdx) = wrapToPi(fd.Coefficient(3));
                        if chIdx == 1
                            modDepthTarget = alpha / 2 * beta;
                        else
                            modDepthTarget = (1+alpha/2) * alpha / (2 + alpha) * beta;
                        end
                        modDepthMeasured(chIdx,ff,aa) = (k(chIdx) * fd.Coefficient(1)/V0/modDepthTarget - 1);
                        
                        % Plot
                        figure(34824+chIdx)
                        fd.NPlot = 1e6;
                        plot(t.',s.',fd.FitPlotData(:,1),fd.FitPlotData(:,2));
                        xlim([t(1),t(1)+10e-6])
                        title("Sine Fit, KP" + chIdx)
                        drawnow 

                        figure(3482+chIdx)
                        plot(1:numel(scopeMl),scopeMl,1:numel(targetMl),targetMl)
                        title("KP" + chIdx )
                        legend("Measured","Target")
                        drawnow 
                    end
                    V0Measured(ff,aa) = (abs(V(1) - V(2)) - V0)/V0;
                    phaseDiffMeasured(ff,aa) = (abs(diff(phase)) - pi)/pi;
                    pause(0.1)
                    disp([aa,ff])
                end
            end
            plotError(V0Measured,"$V_0$")
            plotError(phaseDiffMeasured,"Phase Difference")
            plotError(squeeze(modDepthMeasured(1,:,:)),"Modulation Depth, KP1")
            plotError(squeeze(modDepthMeasured(2,:,:)),"Modulation Depth, KP2")

            function plotError(data,tt)
                figure
                imagesc(data,XData=alphaList * beta,YData=  fList/ f0)
                xlabel("$\alpha$")
                ylabel("$\Omega$")
                cb = colorbar;
                cb.Label.String = "Normalized Error";
                title(tt,'Interpreter','latex')
                render
                clim([-max(abs(data(:))),max(abs(data(:)))])
                colormap(bluewhitered)
            end

            for chIdx = 1:obj.NChannel
                close(figure(4830+chIdx))
                figure(4830+chIdx)
                imagesc(errorList(:,:,chIdx),'XData',alphaList,'YData',fList / f0);
                xlabel("$\alpha$")
                ylabel("$\Omega$")
                cb = colorbar;
                cb.Label.String = "Error, KP"+chIdx;
                title("KP" + chIdx + ", V0 = " + V0 + ", beta = " + obj.Beta + ...
                    " Mean Error = " + mean(errorList(:,:,chIdx),"all"))
                clim([0,0.03])
                render
            end
            obj.setHardware
        end

        function targetWfl = getKpModTarget(obj,chIdx,V0,f,alpha,beta,nCycle,phi)
            % Get the target optical waveform for the given KP parameters
            calibName = "KP" + chIdx + "Depth2Pd";
            kdCalib = loadVar("LatticeCalib.mat",calibName);
            % which("LatticeCalib.mat")
            sr = obj.SamplingRateAwg;
            duration = 1/f * nCycle;

            rollOff = obj.PdRollOff(chIdx,f); % Takes into account the photodiode induced rolloff from selected gains.
            if nargin == 7
                phi = obj.getPhaseTarget(V0,alpha,beta);
            end

            if obj.IsUseCorrection
                V0=V0*obj.CorrFactor(chIdx);
            end

            if chIdx == 1
                depthWf = SineWave(...
                    frequency    = f,...
                    amplitude    = alpha * beta * V0,...
                    offset       = alpha / 2 * V0,...
                    samplingRate = sr,...
                    duration     = duration,...
                    phase        = pi + phi ...
                    );
            else
                depthWf = SineWave(...
                    frequency    = f,...
                    amplitude    = (1+alpha/2) * V0 * (alpha/(2+alpha)) * 2 * beta,...
                    offset       = (1+alpha/2) * V0,...
                    samplingRate = sr,...
                    duration     = duration,...
                    phase        = phi ...
                    );
            end
            targetWf = SineWave(...
                frequency    = f,...
                amplitude    = range(kdCalib(depthWf.Sample)) * rollOff,...
                offset       = kdCalib(depthWf.Offset),...
                samplingRate = sr,...
                duration     = duration,...
                phase        = depthWf.Phase ...
                );
            targetWfl = WaveformList("1",waveformOrigin = {targetWf},samplingRate = sr);
        end

        function targetWfl = getGenModTarget(obj,chIdx,MeanDepth,f, ModDepth, nCycle,phi) %%Still Incomplete, need to think about how to createnew PhaseTarget function
            % Get the target optical waveform for the given KP parameters
            calibName = "KP" + chIdx + "Depth2Pd";
            kdCalib = loadVar("LatticeCalib.mat",calibName);
            sr = obj.SamplingRateAwg;
            duration = 1/f * nCycle;

            rollOff = obj.PdRollOff(chIdx,f);
            if nargin < 8
                phi = 0;
            end

            if obj.IsUseCorrection
                MeanDepth=MeanDepth*obj.CorrFactor(chIdx);
                ModDepth=ModDepth*obj.CorrFactor(chIdx);
            end

            
            depthWf = SineWave(...
                frequency    = f,...
                amplitude    = ModDepth,...
                offset       = MeanDepth,...
                samplingRate = sr,...
                duration     = duration,...
                phase        = phi ...
                );
            
            targetWf = SineWave(...
                frequency    = f,...
                amplitude    = range(kdCalib(depthWf.Sample)) * rollOff,...
                offset       = kdCalib(depthWf.Offset),...
                samplingRate = sr,...
                duration     = duration,...
                phase        = depthWf.Phase ...
                );
            targetWfl = WaveformList("1",waveformOrigin = {targetWf},samplingRate = sr);
        end

        function targetWfl = getKpRampTarget(obj,chIdx,V0,alpha,beta, rampTimeSet)
            if nargin<6
                rampTimeSet=obj.RampTime;
            end
            % Get the target optical waveform for the given KP parameters
            calibName = "KP" + chIdx + "Depth2Pd";
            kdCalib = loadVar("LatticeCalib.mat",calibName);
            sr = obj.SamplingRateRamp;

            phi = obj.getPhaseTarget(V0,alpha,beta);
            % if obj.IsInverted
            %     phi = asin(-2/alpha/beta);
            % else
            %     phi = 0;
            % end
            % phi = real(phi);

            if obj.IsUseCorrection
                V0=V0*obj.CorrFactor(chIdx);
            end

            if chIdx == 1
                VRamp = alpha/2 * V0 * (1 + beta * sin(phi + pi));
            else
                VRamp = (alpha/2 +1) * V0 * (1 + beta * alpha / (alpha + 2) * sin(phi));
            end
            wfRamp = TanhRamp(...
                duration=rampTimeSet,...
                rampTime=rampTimeSet,...
                startValue=kdCalib(0),...
                stopValue=kdCalib(VRamp),samplingRate = sr);

            targetWfl = WaveformList("1",waveformOrigin = {wfRamp},samplingRate = sr);
        end

        function targetWfl = getTanhRampTarget(obj,chIdx,Vinit, V0, rampTimeSet)
            %Extracts a waveformlist with a tanhramp with given parameters
            %without relying on alpha and beta for the waveform, just
            %expecte lattice depths in Er. 
            if nargin<5
                rampTimeSet=obj.RampTime;
            end

            if obj.IsUseCorrection
                V0=V0*obj.CorrFactor(chIdx);
                Vinit=Vinit*obj.CorrFactor(chIdx);
            end
            % Get the target optical waveform for the given KP parameters
            calibName = "KP" + chIdx + "Depth2Pd";
            kdCalib = loadVar("LatticeCalib.mat",calibName);
            sr = obj.SamplingRateRamp;
            wfRamp = TanhRamp(...
                duration=rampTimeSet,...
                rampTime=rampTimeSet,...
                startValue=kdCalib(Vinit),...
                stopValue=kdCalib(V0),samplingRate = sr);
            targetWfl = WaveformList("1",waveformOrigin = {wfRamp},samplingRate = sr);
        end

        function phi = getPhaseTarget(obj,V0,alpha,beta)
            VTarget = obj.getInitialDepthTarget(V0);
            if obj.IsInverted
                VTarget = - VTarget;
            end

            phi = asin((VTarget/V0 - 1)/alpha/beta);
            if ~isreal(phi)
                warning("The phase is not real. Check your VTarget, alpha, beta values")
                phi = real(phi);
            end
        end

        function VTarget = getInitialDepthTarget(obj,V0)
            if ~isempty(obj.InitialDepth)
                VTarget = obj.InitialDepth;
            else
                VTarget = V0;
            end
        end

        function controlWfl = predictKp(obj,chIdx,V0,f,alpha,beta,nCycle,rampTime,isBm, isrunningExp, bmTime, holdTime, isReference, isPulse, pulseTime, pulseDepth)
            % Build the full experimental waveform for one channel:
            %   ramp -> [hold] -> mod (or static reference) -> [bandmapping ramp-down]
            %   ramp -> [hold] -> mod (or static reference) -> [lattice pulse -> lattices off]
            % holdTime    (NEW, s, default 0): hold at the ramp's end value before the mod starts.
            % isReference (NEW, default false): replace the modulation by the trained static
            %             reference (each beam at its DC depth) for the same nCycle/f duration.
            % isPulse     (NEW, default false): after the mod/reference, KP1 stays at its mod-end
            %             depth and KP2 goes to KP1 + pulseDepth [Er] for pulseTime [s], so the
            %             effective lattice V_KP2 - V_KP1 = pulseDepth; then both beams are off
            %             for PulseOffTime. The segments before are not changed. See getKpPulseInfo.
            if nargin<10
                isrunningExp=0;
            end

            if nargin<11
                bmTime=obj.BmTime;
            else
                obj.BmTime=bmTime;
            end

            if nargin<12 || isempty(holdTime)
                holdTime = 0;
            end

            if nargin<13 || isempty(isReference)
                isReference = false;
            end

            if nargin<14 || isempty(isPulse)
                isPulse = false;
            end
            if nargin<15 || isempty(pulseTime)
                pulseTime = 0;
            end
            if nargin<16 || isempty(pulseDepth)
                pulseDepth = 0;
            end

            if isrunningExp
                obj.IsTraining=0;
            end

            if isReference && isBm
                error("KpPredistortion:refBm", ...
                    "Bandmapping after the static reference is not supported yet: the trained BM ramp-down starts from the Vi levels, not from the DC levels the reference ends on.")
            end

            if isPulse && isBm
                error("KpPredistortion:pulseBm", ...
                    "Choose either the lattice pulse or the bandmapping ramp-down: both end the waveform.")
            end
            if isPulse
                % checks the inputs (and warns about levels) before the long lookups below
                pulseInfo = obj.getKpPulseInfo(chIdx,V0,alpha,beta,isReference,nCycle,pulseTime,pulseDepth);
            end

            if nCycle > 0
                if isReference
                    wflMod = obj.predictKpRef(chIdx,V0,f,alpha,nCycle);
                else
                    wflMod = obj.predictKpMod(chIdx,V0,f,alpha,beta,nCycle,1,false);
                end
            end
            wflRamp = obj.predictKpRamp(chIdx,V0,alpha,beta,1,false,rampTime);

            % Segments before the modulation: the ramp, plus the optional hold at its end value
            preOrigin = {wflRamp.WaveformOrigin{1}};
            if holdTime > 0
                rampSample = wflRamp.Sample;
                preOrigin{end+1} = obj.makeHoldWaveform(rampSample(end),holdTime);
            end

            if nCycle > 0
                rampSample = wflRamp.Sample;
                endControlVal = rampSample(end);
                tTriansient = obj.IgnoredTime * 2;
                nS = tTriansient * obj.SamplingRateAwg;
                sIdx = 1:nS;
                wfMod = wflMod.WaveformOrigin{1};
                if obj.IsRampUpModulation
                    wfMod.SampleData(sIdx) = endControlVal * flip(sIdx-1)/(nS-1) + wfMod.SampleData(sIdx).' .* (sIdx-1)/(nS-1);
                end
                if isBm
                    % the next 6  lines are for no Bm training
                    % wfRampDown = LinearRamp(...
                    %     duration = obj.BmTime,...
                    %     rampTime = obj.BmTime,...
                    %     startValue = wfMod.SampleData(end),...
                    %     stopValue = -0.5);
                    % controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1},wfMod,wfRampDown},samplingRate = obj.SamplingRateAwg);
                    
                    %Use next two lines if trying to use training for kprampdown (other option is above):              
                    wfRampDown = obj.predictKpRamp(chIdx,V0,alpha,beta,1,false, obj.BmTime, false);
                    controlWfl = WaveformList("c",waveformOrigin=[preOrigin,{wfMod,wfRampDown.WaveformOrigin{1}}],samplingRate = obj.SamplingRateAwg);
                else
                    controlWfl = WaveformList("c",waveformOrigin=[preOrigin,{wfMod}],samplingRate = obj.SamplingRateAwg);
                end
            else
                if isBm
                    % wfRampDown = LinearRamp(...
                    %     duration = obj.BmTime,...
                    %     rampTime = obj.BmTime,...
                    %     startValue = wflRamp.Sample(end),...
                    %     stopValue = -0.5);
                    % controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1},wfRampDown},samplingRate = obj.SamplingRateAwg);
                    % Use lines for KpRampDown with training.
                    wfRampDown = obj.predictKpRamp(chIdx,V0,alpha,beta,1,false, obj.BmTime, false);
                    controlWfl = WaveformList("c",waveformOrigin=[preOrigin,{wfRampDown.WaveformOrigin{1}}],samplingRate = obj.SamplingRateAwg);
                elseif holdTime > 0
                    controlWfl = WaveformList("c",waveformOrigin=preOrigin,samplingRate = obj.SamplingRateAwg);
                else
                    controlWfl = wflRamp;
                end
            end

            % (NEW) lattice pulse, then all lattices off, appended after the mod/reference
            if isPulse
                if chIdx == 1
                    % KP1 holds its trained end-of-mod level: the trained ramp's end value
                    % (as "hold before mod" plays it), or the trained reference level
                    if nCycle > 0 && isReference
                        xEnd = wflMod.Sample;
                        pulseInfo.LevelSource = "trained reference";
                    else
                        xEnd = wflRamp.Sample;
                        pulseInfo.LevelSource = "trained ramp end";
                    end
                    pulseInfo.Level = xEnd(end);
                end
                controlWfl = obj.appendKpPulse(controlWfl,pulseInfo);
            end

            % (NEW) one-line warning per segment whose trained waveform is not an exact match
            obj.checkKpLookup(chIdx,V0,f,alpha,beta,nCycle,rampTime,isBm,isReference);
        end

        function [controlWfl,targetWfl,isExact] = predictKpMod(obj,chIdx,V0,f,alpha,beta,nCycle,laserPower,isDc,phi)
            % Predict control waveform from KP parameters
            if ~isempty(obj.Dataset(chIdx).KpParameter)
                [~,isExact] = obj.findKpModData(chIdx,V0,f,alpha,beta);
            else
                isExact = false; % empty dataset (e.g. right after ClearKpDataset): nothing to overwrite
            end
            % isExact=false;
            sr = obj.SamplingRateAwg;
            duration = 1/f * nCycle;
            targetWfl = obj.getKpModTarget(chIdx,V0,f,alpha,beta,nCycle);
            targetWf = targetWfl.WaveformOrigin{1};
            if nargin == 10
                targetWf.Phase = phi;
            end
            if ~isreal(targetWf.Phase)
                warning("Wrong target phase.")
                targetWf.Phase = real(targetWf.Phase);
            end
            tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
            if isDc
                rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
                controlWfSampe = slmeval(targetWf.Sample,rampCalib);
                controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
                controlWf.SampleData = controlWfSampe;
                controlWf.TimeData = tList;
            elseif obj.Method == "ILC"
                nRs = 1;
                % tCut = obj.IgnoredTime;
                [controlVoltage,isExact,runIdxUsed] = obj.findKpModData(chIdx,V0,f,alpha,beta);
                % controlVoltage = resample(controlVoltage,sr * nRs, sr);
                sr = sr * nRs;
                T = 1/f;
                nIgnoredCycle = 1;
                num_periods = floor(length(controlVoltage) / (T * sr));
                L_analysis = round(num_periods * T * sr);
                x_trunc = controlVoltage(1:L_analysis);
                t_orig = 0:1/sr:numel(controlVoltage)/sr*2;
                t_orig = t_orig(1:numel(controlVoltage));
                t_trunc = t_orig(1:L_analysis);
                sPerCycle = round(T * sr);
                x_trunc = x_trunc(sPerCycle * nIgnoredCycle + 1:end-sPerCycle * nIgnoredCycle);
                t_trunc = t_trunc(sPerCycle * nIgnoredCycle + 1:end-sPerCycle * nIgnoredCycle);
                L_analysis = numel(x_trunc);
                
                % Define how many harmonics to extract (up to Nyquist)
                % max_k = floor((sr/2) / f); % Divided the number of orders by ten to save time
                max_k = 40;
                ck = zeros(max_k + 1, 1); % Store complex coefficients

                for k = 0:max_k
                    % Create the complex exponential basis function for this harmonic
                    basis = exp(-1j * 2 * pi * k * f * t_trunc);

                    % Project the signal onto the basis (The Discrete Fourier Integral)
                    % This is the manual equivalent of the FFT at a specific frequency
                    ck(k+1) = (1/L_analysis) * sum(x_trunc .* basis);
                end

                %% 3. Reconstruction for New Duration
                % tic;
                new_duration = (nCycle+2 * nIgnoredCycle) / f;
                t_new = (0:1/sr:new_duration-1/sr)';
                reconstructed = zeros(size(t_new));
                % Sum the harmonics (Synthesis)
                % We skip k=0 (DC) in the loop and add it separately
                tShift = mod(targetWf.Phase,2*pi) / 2 / pi * T;
                % (NEW) Beam timing: evaluating the trained (periodic) control later by
                % beamShift makes this channel's light content line up with KP2's.
                % Only for experiment predictions (training always passes phi explicitly).
                beamShift = 0;
                if nargin < 10 && obj.IsAlignBeamTiming
                    beamShift = obj.getBeamShift(chIdx,runIdxUsed);
                end
                t = t_new + tShift + beamShift;
                for k = 1:max_k
                    % We use 2 * real(ck * exp(jwt)) to account for negative frequencies
                    reconstructed = reconstructed + ...
                        2 * real(ck(k+1) * exp(1j * 2 * pi * k * f * t));
                end

                % kList = (1:max_k).';
                % TT = exp(1j * 2 * pi * kList * f * t.');
                % reconstructed = 2 * real(ck(2:max_k+1).' * TT).';
                % toc;

                % Add the DC offset (k=0)
                controlVoltage = reconstructed + real(ck(1));
                controlVoltage = resample(controlVoltage,sr/nRs,sr);
                sPerCycle = round(T * sr/nRs);
                controlVoltage = controlVoltage(sPerCycle * nIgnoredCycle + 1:end-sPerCycle*nIgnoredCycle);


                tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime * 2;
                tList = tList(1:numel(controlVoltage));
                controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
                controlWf.SampleData = controlVoltage;
                controlWf.TimeData = tList;
                targetWfl.WaveformOrigin{1}.Duration = tList(end) - tList(1);
            else
                controlWf = obj.predictAwg(chIdx,targetWf,laserPower);
            end
            controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        end

        function controlWfl = predictKpRef(obj,chIdx,V0,f,alpha,nCycle)
            % (NEW) Static reference segment: constant control at the trained DC level
            % (from getKpRefData), with exactly as many samples as predictKpMod would
            % give for the same f and nCycle, so reference and mod runs last equally long.
            sr = obj.SamplingRateAwg;
            yRef = obj.findKpRefData(chIdx,V0,alpha,true);
            level = obj.refLevel(yRef);
            T = 1/f;
            nIgnoredCycle = 1; % same bookkeeping as predictKpMod
            nNew = numel(0:1/sr:(nCycle+2*nIgnoredCycle)/f-1/sr);
            nRef = nNew - 2*round(T*sr)*nIgnoredCycle;
            tList = (0:nRef-1)/sr;
            controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
            controlWf.SampleData = repmat(level,nRef,1); % column, like predictKpMod's output
            controlWf.TimeData = tList;
            controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        end

        function wf = makeHoldWaveform(obj,value,holdTime)
            % (NEW) Constant segment at 'value' [AWG V] lasting holdTime, at the AWG rate
            sr = obj.SamplingRateAwg;
            tList = 0:1/sr:holdTime;
            wf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
            wf.SampleData = repmat(value,numel(tList),1);
            wf.TimeData = tList;
        end

        function info = getKpPulseInfo(obj,chIdx,V0,alpha,beta,isReference,nCycle,pulseTime,pulseDepth)
            % (NEW) Everything predictKp needs for the lattice pulse on channel chIdx.
            % At the end of the mod (integer cycles, so back at the start phase) KP1 is at
            % v1 and KP2 at v2 (getKpEndDepth). During the pulse only KP2 changes:
            %   KP1: stays at v1
            %   KP2: v1 + pulseDepth   ->  V_eff = V_KP2 - V_KP1 = pulseDepth
            % so pulseDepth is the effective lattice in Er with the same sign convention as V0
            % (> 0: KP2 dominant as usual, < 0: KP1 dominant). E.g. mod ending at KP1 300 /
            % KP2 310 with pulseDepth = 100: KP2 -> 400, KP1 stays at 300. Then both beams go
            % fully off (VoltageRange(1) = -1 V, the AWG idle level) for PulseOffTime.
            % Levels: KP1 holds its trained end-of-mod AWG level (the trained ramp's end value,
            % or the trained reference level after a reference); predictKp / checkKpPulse fill
            % it in, so info.Level is NaN here for KP1. KP2's level is trained
            % (IsTrainedPulseLevel, getKpPulseData) or from the static calibration
            % (LatticeCalib.mat, with CorrFactor when IsUseCorrection).
            % Timing: the mod (and everything before it) is never changed. KP2 is the timing
            % reference; KP1's turn-off is moved by the KP1 - KP2 light delay (getPulseSkew)
            % so both beams go dark together. Both channels keep the same total length.
            sr = obj.SamplingRateAwg;
            if ~(isscalar(pulseTime) && isfinite(pulseTime) && pulseTime > 0)
                error("KpPredistortion:pulseTime","Pulse time must be a positive number of seconds (got %s).",mat2str(pulseTime));
            end
            if ~(isscalar(pulseDepth) && isfinite(pulseDepth))
                error("KpPredistortion:pulseDepth","Pulse depth must be a finite number of Er (got %s).",mat2str(pulseDepth));
            end
            nPulse = round(pulseTime * sr);
            if nPulse < 2
                error("KpPredistortion:pulseTooShort","Pulse time %.4g ns is shorter than two AWG samples (%.4g ns).",pulseTime*1e9,2e9/sr);
            end
            if abs(nPulse/sr - pulseTime) > 0.01/sr
                obj.kpWarning("KpPredistortion:pulseRounded","Pulse time %.6g ns rounded to %d AWG samples = %.6g ns.",pulseTime*1e9,nPulse,nPulse/sr*1e9);
            end
            nOffBase = round(obj.PulseOffTime * sr);
            if ~(nOffBase >= 2)
                error("KpPredistortion:pulseOffTime","PulseOffTime (%.4g us) must be at least two AWG samples: the waveform has to end with the lattices off.",obj.PulseOffTime*1e6);
            end

            [v1,v2] = obj.getKpEndDepth(V0,alpha,beta,isReference && nCycle > 0);
            depth2 = v1 + pulseDepth;
            if depth2 < 0
                error("KpPredistortion:pulseDepthNegative", ...
                    "Pulse depth %.4g Er needs KP2 at %.4g Er (KP1 stays at %.4g Er at the end of the mod): KP2 cannot go below 0. The most negative pulse here is %.4g Er.", ...
                    pulseDepth,depth2,v1,-v1);
            end

            info = struct();
            info.ChIdx = chIdx;
            info.PulseTime = nPulse / sr;            % as played
            info.NPulse = nPulse;
            info.EffectiveDepth = pulseDepth;
            info.EndDepth = [v1, v2];                % [Er] KP1, KP2 at the end of the mod
            info.PulseDepths = [v1, depth2];         % [Er] KP1, KP2 during the pulse
            info.Depth = info.PulseDepths(chIdx);    % this beam during the pulse
            if chIdx == 1
                info.Level = NaN;                    % trained end-of-mod level, set by the caller
                info.LevelSource = "trained end of mod";
            elseif obj.IsTrainedPulseLevel
                [info.Level,isEx,idx,~,bracket] = obj.findKpPulseLevel(depth2,true);
                if isEx
                    info.LevelSource = sprintf("trained (#%d)",idx);
                else
                    info.LevelSource = sprintf("trained (interpolated %.4g - %.4g Er)",bracket(1),bracket(2));
                    % (NEW) one line, like the inexact mod/ramp lookups
                    obj.kpWarning("KpPredistortion:inexactLookup", ...
                        "KP2 pulse: no level trained at %.6g Er (V0 %.10g, alpha %.10g, %s, pulse %+.10g Er); interpolated between the trained %.6g and %.6g Er.", ...
                        depth2,V0,alpha,obj.pulseStartText(isReference && nCycle > 0,V0),pulseDepth,bracket(1),bracket(2));
                end
                info.Level = min(max(info.Level,obj.VoltageRange(1)),obj.VoltageRange(2));
            else
                info.Level = obj.depthToStaticLevel(chIdx,info.Depth);
                info.LevelSource = "calibration";
            end
            info.OffLevel = obj.VoltageRange(1);

            % Edge timing: KP2 is the reference. KP1's light lags KP2's by skew, so KP1
            % is switched off nShift samples earlier (later if skew < 0) in AWG time.
            [skew,info.SkewSource] = obj.getPulseSkew();
            info.Skew = skew;                         % KP1 - KP2 light delay [s]
            info.NShift = 0;
            if chIdx == 1
                info.NShift = round(skew * sr);
            end
            nOn = nPulse - info.NShift;
            if nOn < 0
                obj.kpWarning("KpPredistortion:pulseShift","KP1 turn-off can only be moved to the end of the mod: it goes dark %.4g ns after KP2.",-nOn/sr*1e9);
                nOn = 0;
            end
            info.NOn = nOn;                           % samples at Level after the mod
            info.NOff = nOffBase + nPulse - nOn;      % samples off; NOn + NOff is the same on both channels
            if info.NOff < 2
                error("KpPredistortion:pulseOffTime","PulseOffTime is too short for the %.4g ns timing correction.",skew*1e9);
            end
        end

        function txt = pulseStartText(obj,isReference,V0)
            % (NEW) "reference", or "Vi 20 inverted" / "Vi 20 non-inverted" (current settings)
            if isReference
                txt = "after the reference";
            elseif obj.IsInverted
                txt = sprintf("Vi %.10g inverted",obj.getInitialDepthTarget(V0));
            else
                txt = sprintf("Vi %.10g non-inverted",obj.getInitialDepthTarget(V0));
            end
        end

        function [v1,v2] = getKpEndDepth(obj,V0,alpha,beta,isReference)
            % (NEW) Depths [Er] of KP1 and KP2 where the mod (an integer number of cycles,
            % so back at its start phase) ends, i.e. the ramp's end point; for the static
            % reference, the DC depths. Same formulas and settings (IsInverted,
            % InitialDepth) as the training targets; CorrFactor is applied later.
            if isReference
                v1 = alpha/2 * V0;
                v2 = (1 + alpha/2) * V0;
            else
                phi = obj.getPhaseTarget(V0,alpha,beta);
                v1 = alpha/2 * V0 * (1 - beta * sin(phi));
                v2 = (1 + alpha/2) * V0 + alpha * beta * V0 / 2 * sin(phi);
            end
        end

        function [level,source] = getKpEndLevel(obj,chIdx,V0,alpha,beta,rampTime,isReference)
            % (NEW) Trained AWG level [V] of beam chIdx where the mod ends: the end value of
            % the trained ramp (= mod start = mod end depth; the same value "hold before mod"
            % plays), or the trained static reference level after a reference.
            if isReference
                yRef = obj.findKpRefData(chIdx,V0,alpha,true);
                level = obj.refLevel(yRef);
                source = "trained reference";
            else
                wfl = obj.predictKpRamp(chIdx,V0,alpha,beta,1,false,rampTime);
                x = wfl.Sample;
                level = x(end);
                source = "trained ramp end";
            end
        end

        function level = depthToStaticLevel(obj,chIdx,depth)
            % (NEW) AWG level [V] for a constant depth [Er] of beam chIdx from the static
            % calibration, limited to VoltageRange (with a warning).
            [level,pd,pdCalib] = obj.staticLevelRaw(chIdx,depth);
            if isstruct(pdCalib) && isfield(pdCalib,'knots') && ~isempty(pdCalib.knots) && pd > max(pdCalib.knots(:))
                obj.kpWarning("KpPredistortion:pulseCalib","KP%d: %.4g Er (%.4g V on the PD) is beyond the calibrated range (%.4g V): the AWG level is extrapolated. Check the pulse with checkKpPulse.", ...
                    chIdx,depth,pd,max(pdCalib.knots(:)));
            end
            if level > obj.VoltageRange(2)
                obj.kpWarning("KpPredistortion:pulseClip","KP%d: %.4g Er needs %.4g V, limited to VoltageRange(2) = %.4g V: the beam will be shallower than asked.", ...
                    chIdx,depth,level,obj.VoltageRange(2));
                level = obj.VoltageRange(2);
            elseif level < obj.VoltageRange(1)
                level = obj.VoltageRange(1);
            end
        end

        function [level,pd,pdCalib] = staticLevelRaw(obj,chIdx,depth)
            % (NEW) AWG level [V] for constant depth(s) [Er] from the static calibration,
            % not limited to VoltageRange (vector input allowed). pd = calibrated PD [V].
            d = depth;
            if obj.IsUseCorrection
                d = d * obj.CorrFactor(chIdx);
            end
            kdCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Depth2Pd");
            pdCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            pd = kdCalib(d);
            level = slmeval(pd,pdCalib);
        end

        function [level,isExact,idx,info,bracket] = findKpPulseLevel(obj,depth,isErrorIfMissing)
            % (NEW) Trained AWG level of KP2 for a constant depth [Er] (option 3, see
            % IsTrainedPulseLevel / getKpPulseData). Uses the newest entry of each trained
            % depth. Exact depth: that entry. Between trained depths: calibration level
            % plus the trained correction (trained - calibration level), interpolated
            % (pchip) between the neighbouring depths. Outside the trained range: error
            % (or NaN when isErrorIfMissing = false).
            if nargin < 3
                isErrorIfMissing = true;
            end
            level = NaN; isExact = false; idx = 0; info = []; bracket = [NaN NaN];
            D = obj.Dataset;
            dList = []; uList = []; iList = [];
            if numel(D) >= 2 && isfield(D,'KpPulseParameter') && isfield(D,'KpPulseLevel') ...
                    && iscell(D(2).KpPulseParameter) && iscell(D(2).KpPulseLevel)
                n = min(numel(D(2).KpPulseParameter),numel(D(2).KpPulseLevel));
                for k = 1:n
                    dk = D(2).KpPulseParameter{k};
                    uk = D(2).KpPulseLevel{k};
                    if isnumeric(dk) && isscalar(dk) && isfinite(dk) && isnumeric(uk) && isscalar(uk) && isfinite(uk)
                        dList(end+1) = dk; uList(end+1) = uk; iList(end+1) = k; %#ok<AGROW>
                    end
                end
            end
            if isempty(dList)
                if isErrorIfMissing
                    error("KpPredistortion:noPulseLevels", ...
                        "IsTrainedPulseLevel is on but no KP2 pulse levels are trained. Train them (getKpPulseData / GUI stage 5) or set IsTrainedPulseLevel = false.");
                end
                return
            end
            % newest entry of each depth (entries are appended in time order)
            [dU,~,ic] = unique(round(dList,6));
            uU = zeros(size(dU)); iU = zeros(size(dU));
            for g = 1:numel(dU)
                last = find(ic == g,1,'last');
                uU(g) = uList(last); iU(g) = iList(last);
            end
            tol = 1e-6 * max(1,abs(depth));
            j = find(abs(dU - depth) <= tol,1);
            if ~isempty(j)
                level = uU(j); isExact = true; idx = iU(j);
            elseif numel(dU) >= 2 && depth > dU(1) && depth < dU(end)
                delta = uU - obj.staticLevelRaw(2,dU);
                level = obj.staticLevelRaw(2,depth) + interp1(dU,delta,depth,'pchip');
                [~,j] = min(abs(dU - depth));
                idx = iU(j);
                bracket = [dU(find(dU < depth,1,'last')), dU(find(dU > depth,1,'first'))];
            elseif isErrorIfMissing
                error("KpPredistortion:pulseLevelRange", ...
                    "KP2 pulse level for %.4g Er is not trained (trained depths %.4g - %.4g Er). Train it (getKpPulseData / GUI stage 5) or set IsTrainedPulseLevel = false.", ...
                    depth,dU(1),dU(end));
            else
                return
            end
            info = obj.getDatasetCell(2,"KpPulseTrainInfo",idx);
        end

        function [skew,source] = getPulseSkew(obj)
            % (NEW) KP1 - KP2 delay of the light [s] for lining up the beams' turn-off.
            if isfinite(obj.PulseSkew)
                skew = obj.PulseSkew;
                source = "PulseSkew";
            else
                skew = 0;
                source = "none (no measureDelay result)";
                try
                    if iscell(obj.DelayFunc) && numel(obj.DelayFunc) >= 2 && ~isempty(obj.DelayFunc{1}) && ~isempty(obj.DelayFunc{2})
                        f0 = obj.FrequencyRange(1);   % same frequency the alignment delays use
                        skew = (obj.DelayFunc{1}(f0) - obj.DelayFunc{2}(f0)) / obj.SamplingRateScope;
                        source = "measureDelay";
                    end
                catch
                    skew = 0;
                end
            end
            if ~isfinite(skew) || abs(skew) > 500e-9
                obj.kpWarning("KpPredistortion:pulseSkew","KP1-KP2 pulse timing of %.4g ns (%s) looks unphysical, not applied. Check measureDelay / checkKpPulse.",skew*1e9,source);
                skew = 0;
                source = source + " (rejected)";
            end
        end

        function controlWfl = appendKpPulse(obj,controlWfl,info)
            % (NEW) Appends one segment after the existing ones (which are not modified):
            % NOn samples at Level (KP2: pulse, KP1: its mod-end depth), then NOff samples
            % at OffLevel.
            sr = obj.SamplingRateAwg;
            if ~isfinite(info.Level)
                error("KpPredistortion:pulseLevel","KP%d: no level for the pulse segment.",info.ChIdx);
            end
            origin = controlWfl.WaveformOrigin;
            x = [repmat(info.Level,info.NOn,1); repmat(info.OffLevel,info.NOff,1)];
            origin{end+1} = obj.makeSampleWaveform(x);
            controlWfl = WaveformList("c",waveformOrigin=origin,samplingRate=sr);
        end

        function kpWarning(~,id,fmt,varargin)
            % (NEW) One-line warning without the stack trace (pulse code)
            msg = sprintf(fmt,varargin{:});
            st = warning('off','backtrace');
            warning(id,'%s',msg);
            warning(st);
        end

        function wf = makeSampleWaveform(obj,x)
            % (NEW) Segment that plays exactly the samples x (column) at the AWG rate
            sr = obj.SamplingRateAwg;
            tList = (0:numel(x)-1)/sr;
            wf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
            wf.SampleData = x(:);
            wf.TimeData = tList;
        end

        

        function [controlWfl,targetWfl,isExact] = predictSineMod(obj,chIdx,V0,f,ModDepth,nCycle,laserPower,isDc,phi)
            % Predict control waveform from KP parameters
            [~,isExact,~,~] = obj.findSineModData(chIdx,V0,f,ModDepth);
            sr = obj.SamplingRateAwg;
            duration = 1/f * nCycle;
            targetWfl = obj.getGenModTarget(chIdx,V0,f,ModDepth,nCycle);
            targetWf = targetWfl.WaveformOrigin{1};
            if nargin == 9
                targetWf.Phase = phi;
            end
            if ~isreal(targetWf.Phase)
                warning("Wrong target phase.")
                targetWf.Phase = real(targetWf.Phase);
            end
            tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
            if isDc
                rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
                controlWfSampe = slmeval(targetWf.Sample,rampCalib);
                controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
                controlWf.SampleData = controlWfSampe;
                controlWf.TimeData = tList;
            elseif obj.Method == "ILC"
                nRs = 1;
                % tCut = obj.IgnoredTime;
                [controlVoltage,isExact,~,success] = obj.findSineModData(chIdx,V0,f,ModDepth);
                if ~success
                    rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
                    controlWfSampe = slmeval(targetWf.Sample,rampCalib);
                    controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
                    controlWf.SampleData = controlWfSampe;
                    controlWf.TimeData = tList;
                else
                    % controlVoltage = resample(controlVoltage,sr * nRs, sr);
                    sr = sr * nRs;
                    T = 1/f;
                    nIgnoredCycle = 1;
                    num_periods = floor(length(controlVoltage) / (T * sr));
                    L_analysis = round(num_periods * T * sr);
                    x_trunc = controlVoltage(1:L_analysis);
                    t_orig = 0:1/sr:numel(controlVoltage)/sr*2;
                    t_orig = t_orig(1:numel(controlVoltage));
                    t_trunc = t_orig(1:L_analysis);
                    sPerCycle = round(T * sr);
                    x_trunc = x_trunc(sPerCycle * nIgnoredCycle + 1:end-sPerCycle * nIgnoredCycle);
                    t_trunc = t_trunc(sPerCycle * nIgnoredCycle + 1:end-sPerCycle * nIgnoredCycle);
                    L_analysis = numel(x_trunc);
                    
                    % Define how many harmonics to extract (up to Nyquist)
                    % max_k = floor((sr/2) / f); % Divided the number of orders by ten to save time
                    max_k = 40;
                    ck = zeros(max_k + 1, 1); % Store complex coefficients
    
                    for k = 0:max_k
                        % Create the complex exponential basis function for this harmonic
                        basis = exp(-1j * 2 * pi * k * f * t_trunc);
    
                        % Project the signal onto the basis (The Discrete Fourier Integral)
                        % This is the manual equivalent of the FFT at a specific frequency
                        ck(k+1) = (1/L_analysis) * sum(x_trunc .* basis);
                    end
    
                    %% 3. Reconstruction for New Duration
                    % tic;
                    new_duration = (nCycle+2 * nIgnoredCycle) / f;
                    t_new = (0:1/sr:new_duration-1/sr)';
                    reconstructed = zeros(size(t_new));
                    % Sum the harmonics (Synthesis)
                    % We skip k=0 (DC) in the loop and add it separately
                    tShift = mod(targetWf.Phase,2*pi) / 2 / pi * T;
                    t = t_new + tShift;
                    for k = 1:max_k
                        % We use 2 * real(ck * exp(jwt)) to account for negative frequencies
                        reconstructed = reconstructed + ...
                            2 * real(ck(k+1) * exp(1j * 2 * pi * k * f * t));
                    end
    
                    % kList = (1:max_k).';
                    % TT = exp(1j * 2 * pi * kList * f * t.');
                    % reconstructed = 2 * real(ck(2:max_k+1).' * TT).';
                    % toc;
    
                    % Add the DC offset (k=0)
                    controlVoltage = reconstructed + real(ck(1));
                    controlVoltage = resample(controlVoltage,sr/nRs,sr);
                    sPerCycle = round(T * sr/nRs);
                    controlVoltage = controlVoltage(sPerCycle * nIgnoredCycle + 1:end-sPerCycle*nIgnoredCycle);
    
    
                    tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime * 2;
                    tList = tList(1:numel(controlVoltage));
                    controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
                    controlWf.SampleData = controlVoltage;
                    controlWf.TimeData = tList;
                    targetWfl.WaveformOrigin{1}.Duration = tList(end) - tList(1);
                end
            else
                controlWf = obj.predictAwg(chIdx,targetWf,laserPower);
            end
            controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        end

        function [controlWfl,targetWfl,isExact] = predictKpRamp(obj,chIdx,V0,alpha,beta,laserPower,isDc, rampTime, isRampup)
            if nargin<8
                rampTime=obj.RampTime;
            end

            if nargin<9
                isRampup=true;
            end
            % Predict control waveform from KP parameters
            isExact = false;
            if obj.IsTraining
                sr = obj.SamplingRateRamp;
            else
                sr = obj.SamplingRateAwg;
            end
            duration = rampTime;
            targetWfl = obj.getKpRampTarget(chIdx,V0,alpha,beta, duration);

            targetWf = targetWfl.WaveformOrigin{1};
            tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
            if isDc
                rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
                controlWfSampe = slmeval(targetWf.Sample,rampCalib);
                controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
                controlWf.SampleData = controlWfSampe;
                controlWf.TimeData = tList;
            elseif obj.Method == "ILC"
                targetDepth = obj.getInitialDepthTarget(V0);
                nCut = 2500;
                tList = targetWf.StartTime :(1/sr) : targetWf.EndTime;
                [controlVoltage,isExact,rampIdx] = obj.findKpRampData(chIdx,V0,alpha,beta,obj.IsInverted,targetDepth, rampTime);
                controlVoltage = resample(controlVoltage,sr,obj.SamplingRateRampSave);
                % (FIX) The closest stored ramp can be shorter than the one requested (e.g. a
                % 10 ms ramp when a 50 ms one is asked for, or a ramp recorded with too short a
                % scope window). It can't be used: in training start from the calibration
                % guess instead; in the experiment, say clearly what is missing.
                if numel(controlVoltage) < numel(tList)
                    if obj.IsTraining
                        [controlWfl,targetWfl] = obj.predictKpRamp(chIdx,V0,alpha,beta,laserPower,true,rampTime,isRampup);
                        isExact = false;
                        return
                    end
                    error("KpPredistortion:rampTooShort", ...
                        "KP%d: stored ramp #%d is %.4g ms long but a %.4g ms ramp was requested. Train this ramp time first (or retrain it with IsGuessUsingOldData = false).", ...
                        chIdx, rampIdx, numel(controlVoltage)/sr*1e3, rampTime*1e3);
                end
                controlVoltage(1:nCut) = repmat(mean(controlVoltage(nCut+1:nCut*2)),1,nCut);
                controlVoltage(end-nCut+1:end) = repmat(mean(controlVoltage(end-nCut*2+1:end-nCut)),1,nCut);
                controlVoltage = controlVoltage(1:numel(tList));
                controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
                controlWf.SampleData = controlVoltage;
                controlWf.TimeData = tList;
                targetWfl.WaveformOrigin{1}.Duration = tList(end) - tList(1);
            else
                controlWf = obj.predictAwg(chIdx,targetWf,laserPower);
            end
            if ~isRampup
                controlWf.SampleData=flip(controlWf.SampleData);
            end

            

            controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        end

        function [controlWfl,targetWfl,isExact] = predictTanhRamp(obj,chIdx,Vinit, V0, laserPower, isDc, rampTime)
            if nargin<7
                rampTime=obj.RampTime;
            end

            
            % Predict control waveform from KP parameters
            isExact = false;
            if obj.IsTraining
                sr = obj.SamplingRateRamp;
            else
                sr = obj.SamplingRateAwg;
            end
            duration = rampTime;
            targetWfl = obj.getTanhRampTarget(chIdx,Vinit, V0, duration);

            targetWf = targetWfl.WaveformOrigin{1};
            tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
            if isDc
                rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
                controlWfSampe = slmeval(targetWf.Sample,rampCalib);
                controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
                controlWf.SampleData = controlWfSampe;
                controlWf.TimeData = tList;
            elseif obj.Method == "ILC" %% This is the tricky one as it needs to handle the absence of the waveform for now and not extract from the empty dataset
                targetDepth = obj.getInitialDepthTarget(V0);
                nCut = 2500;
                tList = targetWf.StartTime :(1/sr) : targetWf.EndTime;
                [controlVoltage,isExact, idxval, success] = obj.findTanhRampData(chIdx,Vinit, V0,rampTime); %This is the line to change, need to work with new dataset
                % disp(idxval)
                % disp(success)
                if success

                controlVoltage = resample(controlVoltage,sr,obj.SamplingRateRampSave);
                controlVoltage(1:nCut) = repmat(mean(controlVoltage(nCut+1:nCut*2)),1,nCut);
                controlVoltage(end-nCut+1:end) = repmat(mean(controlVoltage(end-nCut*2+1:end-nCut)),1,nCut);
                controlVoltage = controlVoltage(1:numel(tList));
                controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
                controlWf.SampleData = controlVoltage;
                controlWf.TimeData = tList;
                targetWfl.WaveformOrigin{1}.Duration = tList(end) - tList(1);

                else
                    disp('Could not extract ramp data, guessing using transfer functions');
                    rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
                    controlWfSampe = slmeval(targetWf.Sample,rampCalib);
                    controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
                    controlWf.SampleData = controlWfSampe;
                    controlWf.TimeData = tList;
                end
            else
                controlWf = obj.predictAwg(chIdx,targetWf,laserPower);
            end
            

            controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        end

        function controlWfl = predictAwg(obj,chIdx,targetWf,laserPower)
            tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
            ns = numel(targetWf.Sample);
            switch obj.Method
                case "LSTM"
                    if obj.IsIncludeAmpOffset
                        predictedAwg = obj.mlWf2realWf(predict(obj.Network{chIdx},...
                            [obj.realScope2MlScope(chIdx,targetWf.Sample,laserPower);...
                            ones(1,ns)*targetWf.Amplitude/2 ./ obj.AmplitudeMaximum(chIdx) * 2;...
                            obj.realScope2MlScope(chIdx,ones(1,ns)*targetWf.Offset,laserPower)...
                            ]));
                    else
                        predictedAwg = obj.mlWf2realWf(predict(obj.Network{chIdx},...
                            [obj.realScope2MlScope(chIdx,targetWf.Sample,laserPower);...
                            ]));
                    end
                case "NARX"
                    ideal_target_mapped = obj.realScope2MlScope(chIdx,targetWf.Sample,laserPower);
                    ideal_target_cell = con2seq(ideal_target_mapped);
                    % 1. Find the maximum delay your network requires
                    % MATLAB stores this automatically in the numInputDelays property
                    net_open = obj.Network{chIdx};
                    max_delay = net_open.numInputDelays;

                    % 2. Extract EXACTLY that many points from the very end of your last DAgger iteration
                    last_X = obj.Dataset(chIdx).X{end}(:, end-max_delay+1:end);
                    last_Y = obj.Dataset(chIdx).Y{end}(:, end-max_delay+1:end);

                    % 3. Convert these small history chunks to sequence format
                    last_X_cell = con2seq(last_X);
                    last_Y_cell = con2seq(last_Y);

                    % 4. Trick preparets into perfectly formatting our initial states (Xi, Ai)
                    % Because last_X_cell is exactly 'max_delay' long, preparets consumes it entirely
                    % to build the initial delay states, leaving no leftover timesteps.
                    % 4. Prime the OPEN-LOOP states
                    [~, Xi_open, Ai_open] = preparets(net_open, last_X_cell, {}, last_Y_cell);

                    % 5. Close the loop AND translate the states!
                    % This converts the 2-input open-loop states into 1-input closed-loop states
                    [net_closed, Xi_closed, Ai_closed] = closeloop(net_open, Xi_open, Ai_open);

                    % 6. Predict!
                    % Now we feed the closed-loop states into the closed-loop network
                    predicted_awg_cell = net_closed(ideal_target_cell, Xi_closed, Ai_closed);
                    predictedAwg = obj.mlWf2realWf(cell2mat(predicted_awg_cell));
                case "MLP"
                    % Define a new desired sine wave target
                    target_Amp = targetWf.Amplitude;       % Volts
                    target_Offset = targetWf.Offset;    % Volts
                    target_Freq = targetWf.Frequency;    % MHz
                    target_Phase = targetWf.Phase;

                    X_new = [target_Freq; target_Amp; target_Offset];

                    % Predict the Fourier coefficients
                    Y_pred = obj.Network{chIdx}(X_new);
                    % Extract coefficients
                    a0 = Y_pred(1);
                    ab_coeffs = Y_pred(2:end); % [a1; b1; a2; b2; ...]

                    % Setup time vector for exactly one period of the target frequency
                    omega = 2 * pi * target_Freq;

                    % Reconstruct the signal
                    predictedAwg = a0 * ones(size(tList)); % Start with DC component

                    for k = 1:numel(ab_coeffs)/2
                        idx_a = 2*k - 1;
                        idx_b = 2*k;

                        ak = ab_coeffs(idx_a);
                        bk = ab_coeffs(idx_b);

                        % Add the k-th harmonic
                        predictedAwg = predictedAwg +...
                            ak * cos(k * omega * tList + k * (target_Phase - 3 * pi / 2)) +...
                            bk * sin(k * omega * tList + k * (target_Phase - 3 * pi / 2));
                    end
            end
            awgSr = obj.SamplingRateAwg;
            controlWfl = InterpolatedWaveform(duration = targetWf.Duration,samplingRate=awgSr);
            controlWfl.TimeData = tList;
            controlWfl.SampleData = predictedAwg;
            

        end

        function updateNetwork(obj)
            tic
            for chIdx = 1:obj.NChannel
                switch obj.Method
                    case "LSTM"
                        obj.Network{chIdx} = trainNetwork(obj.Dataset(chIdx).X, obj.Dataset(chIdx).Y,...
                            obj.NetworkLayers, obj.NetworkOptions);
                        delete(findall(0, 'Type', 'figure', 'Tag', 'NNET_CNN_TRAININGPLOT_UIFIGURE'));
                    case "NARX"
                        num_batches = length(obj.Dataset(chIdx).X);
                        num_timesteps = size(obj.Dataset(chIdx).X{1}, 2);  % e.g., 20000
                        num_features_X = size(obj.Dataset(chIdx).X{1}, 1); % e.g., 3 (Scope Trace, Amp, Offset)
                        num_features_Y = size(obj.Dataset(chIdx).Y{1}, 1); % e.g., 1 (AWG command)

                        % 2. Preallocate the cell arrays for speed
                        X_cell = cell(1, num_timesteps);
                        Y_cell = cell(1, num_timesteps);

                        % 3. Pack the data into concurrent batches!
                        % We slice across all iterations at each specific timestep
                        for t = 1:num_timesteps
                            % Preallocate the matrices for this specific timestep
                            x_step = zeros(num_features_X, num_batches);
                            y_step = zeros(num_features_Y, num_batches);

                            % Gather that exact timestep from every DAgger iteration
                            for b = 1:num_batches
                                x_step(:, b) = obj.Dataset(chIdx).X{b}(:, t);
                                y_step(:, b) = obj.Dataset(chIdx).Y{b}(:, t);
                            end

                            % Store the batch matrix in the cell array
                            X_cell{1, t} = x_step;
                            Y_cell{1, t} = y_step;
                        end
                        % combined_inputs = [X_cell; Y_cell];
                        [Xs, Xi, Ai, Ys] = preparets(obj.Network{chIdx}, X_cell, {}, Y_cell);

                        % Train the network using actual measured scope and actual applied AWG data
                        obj.Network{chIdx} = train(obj.Network{chIdx}, Xs, Ys, Xi, Ai);
                    case "MLP"
                        [obj.Network{chIdx}, ~] = train(obj.Network{chIdx}, cell2mat(obj.Dataset(chIdx).KpParameter), cell2mat(obj.Dataset(chIdx).Y));
                end
            end
            toc
        end

        function saveNetwork(obj)
            net = obj.Network;
            disp('Saving the  model...');
            save('PredistortionModel.mat', net);
            disp('Done! You can now use this model for instant, periodic waveform generation.');
        end

        function saveObj(obj)
            kpp = obj;
            folderName = "B:\_Li\_LithiumData\HardwareLogs\KpPredistortionData";
            save(fullfile(folderName,"KppData_" + string(datetime,'yyyy_MM_dd_HH_mm_ss') + ".mat"),"kpp")
        end

        function sendAndRead(obj,wfl,waitTime)
            if nargin == 2
                waitTime = 0.3;
            end
            % v=obj.Scope.VisaObj;
            %  flush(v, "input");
            % writeread(v, '*OPC?');
            %Forcefully set trigger mode to single
            % writeline(v, sprisntf("TRIG:MODE SING"));
            obj.MainAwg.WaveformList = wfl;
            obj.MainAwg.set
            if obj.IsUsingSpectrum
                pause(0.1)
                obj.MainAwg.upload
            end
            
           
            % status = "";
            % while ~contains(status, "Ready")
            %     status = writeread(v, 'TRIG:STAT?'); % Siglent command for State?
            %     writeread(v, '*OPC?');
            % end %Checks that scope is ready
            % v=obj.Scope.VisaObj;
            % status = "";
            % while ~contains(status, "1")
            %     status = writeread(v, '*OPC?'); % Siglent command for State?
            % end %Checks that keysight is ready

            obj.PulseAwg.trigger;  
            % v2=obj.PulseAwg.VisaDevice;
            % writeline(v2, '*WAI');
            % writeread(v2, '*OPC?');
            pause(waitTime)
            % state=false;
            % trigcount=0;
            % pulsecount=0;
            % while ~state
            %     [state, status]=obj.Scope.isScopeTriggered();
            %     writeread(v, '*OPC?');
            %     disp(status)
            % 
            % end
            % [~,state]=obj.Scope.isScopeTriggered();
            % disp(state);
            % while ~contains(status, "1")
            %     status = writeread(v, '*OPC?'); % Siglent command for State?
            % end %Checks that keysight is ready
            % v2=obj.PulseAwg.VisaDevice;
            % disp(writeread(v, 'TRIG2:COUNt?')
            
            obj.Scope.read
        end

        function laserPower = measureLaserPower(obj)
            % Measure reference laser power for KP1 and KP2
            if obj.IsNormalizeToLaserPower
                pause(0.3)
                wfl = WaveformList("const",waveformOrigin = { ...
                    ConstantWave(duration = obj.Scope.Duration * 1.2, offset = 0)...
                    });
                obj.sendAndRead({wfl,wfl})
                delayPoints = obj.DelayFunc * obj.SamplingRateScope;
                ignoredPoints = obj.IgnoredTime * obj.SamplingRateScope;
                nPoints = round(delayPoints + ignoredPoints);
                laserPower = mean(obj.Scope.Sample(:,nPoints:end),2);
                pause(0.3)
            else
                laserPower = [1;1];
            end
        end

        function [controlMl,targetMl,scopeMl] =  processData(obj,chIdx,targetWf,laserPower,isSaveDelay,isSaveData,isIgnore)
            arguments
                obj KpPredistortion
                chIdx = 1
                targetWf = []
                laserPower = 1
                isSaveDelay = false
                isSaveData = true
                isIgnore = true
            end
            if isIgnore
                ignoredPoints = obj.NIgnoredSample;
            else
                ignoredPoints = 0;
            end
            scopeSr = obj.Scope.SamplingRate;
            awgSr = obj.MainAwg.SamplingRate(1);
            mlSr = awgSr;
            if isSaveData
                obj.Dataset(chIdx).LaserPower(obj.RunIdx) = laserPower;
            end
            scopeRaw = obj.Scope.Sample(chIdx,:);
            awgRaw = obj.MainAwg.WaveformList{chIdx}.Sample;
            awgUp = resample(awgRaw, scopeSr, awgSr);

            %% Compute delay
            if  (obj.Method ~= "MLP" && obj.Method ~= "ILC")
                if isSaveDelay
                    obj.Delay(chIdx) = finddelay(awgUp, scopeRaw);
                end
                if obj.Delay(chIdx) > 0
                    % Scope is delayed relative to AWG (Expected physical reality)
                    scopeAligned = scopeRaw(obj.Delay(chIdx)+1:end);
                else
                    error("Delay is found to be negative. Check if you have a signal.")
                end
            else
                delay = obj.alignDelaySamples(chIdx,targetWf,scopeSr); % (moved to a helper, unchanged)
                scopeAligned = scopeRaw(delay+1:end);
            end

            %% Resample to match the machine learning sampling rate
            scopeMl = resample(scopeAligned, mlSr, scopeSr);
            controlMl   = resample(awgRaw, mlSr, awgSr);

            %% Ensure they match exactly in length
            minLen = min(length(scopeMl), length(controlMl));
            scopeMl = scopeMl(1+ignoredPoints:minLen-ignoredPoints);
            controlMl = controlMl(1+ignoredPoints:minLen-ignoredPoints);
            scopeMl = reshape(scopeMl, 1, []);
            controlMl = reshape(controlMl, 1, []);
            controlMl = obj.realWf2MlWf(controlMl);
            scopeMl = obj.realScope2MlScope(chIdx,scopeMl,laserPower);
            if ~isempty(targetWf)
                targetMl = resample(targetWf.Sample, mlSr, awgSr);
                targetMl = targetMl(1+ignoredPoints:minLen-ignoredPoints);
            else
                targetMl = ones(1,numel(controlMl)) * obj.AmplitudeMaximum(chIdx)/2;
            end
            targetMl = obj.realScope2MlScope(chIdx,targetMl,laserPower);

            %% Save data
            if isSaveData
                obj.Dataset(chIdx).Y{obj.RunIdx} = controlMl;
                obj.Dataset(chIdx).XTarget{obj.RunIdx} = targetMl;
                if ~obj.IsIncludeAmpOffset
                    obj.Dataset(chIdx).X{obj.RunIdx} = scopeMl;
                else
                    % compute offset and amplitude
                    if isSaveDelay
                        windowSize = 1e3;
                    else
                        windowSize = obj.WindowSize;
                    end
                    offset = movmean(scopeMl, windowSize);
                    centeredScope = scopeMl - offset;
                    [amp, ~] = envelope(centeredScope, windowSize, 'peak');
                    obj.Dataset(chIdx).X{obj.RunIdx} = [scopeMl;amp;offset];
                end
            end
        end

        function computeError(obj,batchIdx)
            for b = batchIdx
                runIdx = ((2 + obj.NOffset) + (b-1) * obj.NBatch) : ((1 + obj.NOffset) + (b) * obj.NBatch);
                for chIdx = 1:obj.NChannel
                    be = zeros(1,obj.NBatch);
                    for jj = 1:obj.NBatch
                        measured =  obj.mlScope2realScope(chIdx,obj.Dataset(chIdx).X{runIdx(jj)}(1,:),obj.Dataset(chIdx).LaserPower(runIdx(jj)));
                        target = obj.Dataset(chIdx).XTarget{runIdx(jj)}(1,:);
                        offset = mean(target);
                        be(jj) = obj.computeErrorRaw(measured,target,offset);
                    end
                    obj.BatchError(chIdx,b) = mean(be);
                    obj.BatchErrorStd(chIdx,b) = std(be);
                end
            end
        end

        function er = computeErrorRaw(obj,measured,target,offset)
            arguments
                obj
                measured
                target
                offset = 0.5
            end
            if obj.IsNormalizeError
                er = rms(measured - target)/offset;
            else
                er = rms(measured - target);
            end
        end

        function [controlVoltage,isExact,runIdx] = findKpModData(obj,chIdx,V0,f,alpha,beta)
            % Find the best matched KP control waveform frhom the dataset,
            % then determine if this is an exact match
            A = cell2mat(obj.Dataset(chIdx).KpParameter);
            v = [V0;f;alpha;beta];
            mu = mean(A, 2);
            sig = std(A, 0, 2);
            sig(sig==0) = max(mu(sig == 0),1e-20);
            A_norm = (A - mu) ./ sig;
            v_norm = (v - mu) ./ sig;
            % [~, runIdx] = min(vecnorm(A_norm - v_norm));
            d = vecnorm(A_norm-v_norm);
            runIdx = find(d == min(d), 1, 'last');
            if isempty(runIdx)
                error("can not find matching KP record")
            end
            controlVoltage = obj.Dataset(chIdx).Y{runIdx};
            isExact = all(v == A(:,runIdx));
            
        end

        function [controlVoltage,isExact,runIdx,success] = findSineModData(obj,chIdx,V0,f,ModDepth)
            % Find the best matched KP control waveform from the dataset,
            % then determine if this is an exact match
            try
            A = cell2mat(obj.Dataset(chIdx).SineModParameter);
            v = [V0;f;ModDepth];
            mu = mean(A, 2);
            sig = std(A, 0, 2);
            sig(sig==0) = max(mu(sig == 0),1e-20);
            A_norm = (A - mu) ./ sig;
            v_norm = (v - mu) ./ sig;
            [~, runIdx] = min(vecnorm(A_norm - v_norm));
            if isempty(runIdx)
                error("can not find matching KP record")
            end
            controlVoltage = obj.Dataset(chIdx).SineMod{runIdx};
            isExact = all(v == A(:,runIdx));
            success=true;
            catch
                controlVoltage=zeros(1, 25);
                isExact=[0];
                success=false;
                runIdx=0;
            end
        end

        function [controlVoltage,isExact,runIdx] = findKpRampData(obj,chIdx,V0,alpha,beta,isInverted,targetDepth, rampTime)
            % Find the best matched KP control waveform from the dataset,
            % then determine if this is an exact match
            A = cell2mat(obj.Dataset(chIdx).KpRampParameter);
            v = [V0;alpha;beta;isInverted;targetDepth; rampTime];
            mu = mean(A, 2);
            sig = std(A, 0, 2);
            sig(sig==0) = max(mu(sig == 0),1e-20);
            A_norm = (A - mu) ./ sig;
            v_norm = (v - mu) ./ sig;
            % [~, runIdx] = min(vecnorm(A_norm - v_norm));
            d = vecnorm(A_norm-v_norm);
            runIdx = find(d == min(d), 1, 'last');
            if isempty(runIdx)
                error("can not find matching KP record")
            end
            controlVoltage = obj.Dataset(chIdx).YRamp{runIdx};
            isExact = all(v == A(:,runIdx));
        end

        function [controlVoltage,isExact,runIdx, success] = findTanhRampData(obj,chIdx,Vinit,V0,rampTime)
            % Find the best matched KP control waveform from the dataset,
            % then determine if this is an exact match

            try
            A = cell2mat(obj.Dataset(chIdx).TanhRampParameter);
            v = [Vinit; V0; rampTime];
            mu = mean(A, 2);
            sig = std(A, 0, 2);
            sig(sig==0) = max(mu(sig == 0),1e-20); %Had to add the max value cause it breaks if both sig=0 and mu=0
            A_norm = (A - mu) ./ sig;
            v_norm = (v - mu) ./ sig;
            [~, runIdx] = min(vecnorm(A_norm - v_norm));
            if isempty(runIdx)
                error("can not find matching KP record")
            end
            controlVoltage = obj.Dataset(chIdx).TanhRamp{runIdx};
            isExact = all(v == A(:,runIdx));
            success=true;

            catch
               controlVoltage=zeros(1, 25);
               isExact = [0];
               success = false;
            end
        end

        function wfRescaled = realWf2MlWf(obj,wf)
            voltageRange = obj.VoltageRange;
            wfRescaled = 2 * (wf - voltageRange(1)) ./ (voltageRange(2) - voltageRange(1)) - 1;
        end

        function wfRescaled = mlWf2realWf(obj,wf)
            voltageRange = obj.VoltageRange;
            wfRescaled = ((wf + 1) * (voltageRange(2) - voltageRange(1)) / 2) + voltageRange(1);
        end

        function scopeRescaled = realScope2MlScope(obj,chIdx,scopeTrace,laserPower)
            voltageRange = [0,obj.AmplitudeMaximum(chIdx)./obj.PowerVoltageRange(1)];
            scopeRescaled = 2 * (scopeTrace./laserPower - voltageRange(1)) ./ (voltageRange(2) - voltageRange(1)) - 1;
        end

        function scopeRescaled = mlScope2realScope(obj,chIdx,scopeTrace,laserPower)
            voltageRange = [0,obj.AmplitudeMaximum(chIdx)./obj.PowerVoltageRange(1)];
            scopeRescaled = (((scopeTrace + 1) * (voltageRange(2) - voltageRange(1)) / 2) + voltageRange(1)) * laserPower;
        end

        function [controlWfl,targetWf] = guessFromDc(obj,f,amp,offset,rampCalib,phase)
            % Guess the control voltage from DC calibration
            targetWf = SineWave(...
                frequency    = f,...
                amplitude    = amp,...
                offset       = offset,...
                samplingRate = obj.SamplingRateAwg,...
                duration     = obj.SineDuration,...
                phase = phase ...
                );
            tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
            controlVoltage = slmeval(targetWf.Sample,rampCalib);
            guessWf = InterpolatedWaveform(duration = obj.SineDuration,samplingRate=obj.SamplingRateAwg);
            guessWf.SampleData = controlVoltage;
            guessWf.TimeData = tList;
            controlWfl = WaveformList("guess",samplingRate=obj.SamplingRateAwg,waveformOrigin={guessWf});
        end

        function plot(obj,runIdx,timeRange)
            arguments
                obj
                runIdx
                timeRange = [0.5e-4,0.6e-4]
            end
            if runIdx > obj.RunIdx
                error("runIdx too large")
            end
            sr = obj.SamplingRateMl;
            fig = figure(243);
            tiledlayout(2,2)
            for chIdx = 1:obj.NChannel
                ax = nexttile(chIdx);
                scopeMl = obj.mlScope2realScope(chIdx,obj.Dataset(chIdx).X{runIdx}(1,:),obj.Dataset(chIdx).LaserPower(runIdx));
                awgMl = obj.mlWf2realWf(obj.Dataset(chIdx).Y{runIdx}(1,:));
                targetMl = obj.Dataset(chIdx).XTarget{runIdx}(1,:);
                nSample = numel(scopeMl);
                t = 0:(1/sr):(nSample/sr - 1/sr);
                tIdx = t>=timeRange(1) & t<=timeRange(2);
                t = t * 1e3;
                plot(ax,t(tIdx),scopeMl(tIdx),t(tIdx),targetMl(tIdx))
                xlabel("Time [ms]")
                ylabel("Photodiode Voltage [V]")
                legend("Measured","Target")
                ax.Title.String = "KP" + chIdx;

                ax = nexttile(2 + chIdx);
                plot(ax,t(tIdx),awgMl(tIdx))
                xlabel("Time [ms]")
                ylabel("AWG Voltage [V]")

            end
        end

        function plotTrainingProgress(obj)
            iter = size(obj.BatchError,2);
            iter = 1:iter;
            close(figure(42423))
            figure(42423)
            hold on
            for chIdx = 1:obj.NChannel
                eb(chIdx) = errorbar(iter,obj.BatchError(chIdx,:),obj.BatchErrorStd(chIdx,:),'.');
                legend(eb(chIdx),"KP"+chIdx)
            end
            hold off
            xlabel("Iteration Number")
            if obj.IsNormalizeError
                ylabel("Normalized Batch RMS Error")
            else
                ylabel("Batch RMS Error [V]")
            end
            render
            for chIdx = 1:obj.NChannel
                eb(chIdx).LineStyle = '-';
            end
            box on
            drawnow 
        end

        function plotLaserPower(obj)
            runs = numel(obj.Dataset(1).LaserPower);
            runs = 1:runs;
            close(figure(42523))
            figure(42523)
            l = plot(runs,obj.Dataset(1).LaserPower,'.');
            xlabel("Run Index")
            ylabel("Precilaser Power [a.u.]")
            render
            l.LineStyle = '-';
            box on
            drawnow 
        end

        function setScopeSine(obj)
            % Set scope duration based on sine pulse duration.
            % (FIX) The record must cover the waveform plus the AWG->scope delay; use the
            % shortest 1-2-5 duration that does (80 us -> 100 us, same as before). The old
            % 10^round(log10(SineDuration)) cut the waveform short for ~98-316 us and >1 ms.
            delayMax = 5e-6;
            if ~isempty(obj.DelayTimeEstimated)
                delayMax = max([obj.DelayTimeEstimated(:); delayMax]);
            end
            need = obj.SineDuration + delayMax + 5e-6;     % + margin
            k = floor(log10(need));
            steps = [1 2 5 10];
            dur = steps(find(steps*10^k >= need*(1 - 1e-9), 1)) * 10^k;
            obj.Scope.Duration = dur;
            obj.Scope.NSample = round(obj.SamplingRateScope * dur);
            obj.Scope.set
            % pause(0.3)
            obj.Scope.startFromEdge
        end

        function setScopeChirp(obj)
            % Set scope duration based on chirp pulse duration
            obj.Scope.Duration = 10^round(log10(obj.ChirpDuration));
            obj.Scope.NSample = obj.SamplingRateScope * 10^round(log10(obj.ChirpDuration));
            obj.Scope.set
            % pause(0.3)
            obj.Scope.startFromEdge
        end

        function setScopeRamp(obj, rampTime)

            if nargin<2
                rampTime=obj.RampTime;
            end
            % obj.Scope.Duration = obj.RampTime;
            % (FIX) The record must cover the whole ramp plus the delay. Ramps up to ~19 ms
            % (incl. the BM ramp-downs) keep the 20 ms window and 200-499 ms ramps the 500 ms
            % window, as before; the ramps in between (50 ms -> 100 ms, 100 ms -> 200 ms) used
            % to get 20 ms and were cut off. NSample stays 2e6, so the scope sample rate drops
            % for long ramps (still >= 4 MS/s up to 499 ms, far above the ramp's bandwidth).
            need = rampTime + 1e-3;
            k = floor(log10(need));
            steps = [1 2 5 10];
            obj.Scope.Duration = max(20e-3, steps(find(steps*10^k >= need*(1 - 1e-9), 1)) * 10^k);
            obj.Scope.NSample = 2e6;
            obj.Scope.set
       
            % pause(0.3)
            obj.Scope.startFromEdge
        end
    
        function setScopeRangeKp(obj,V0,alpha)
            for chIdx = 1:obj.NChannel
                calibName = "KP" + chIdx + "Depth2Pd";
                kdCalib = loadVar("LatticeCalib.mat",calibName);
                if obj.IsUseCorrection
                    V0=V0*obj.CorrFactor(chIdx);
                end
                if chIdx == 1
                    VRange = kdCalib(alpha * V0) * 1.1;
                else
                    VRange = kdCalib((alpha + 1) * V0) * 1.1;
                end
                % obj.Scope.VerticalRange(chIdx) = VRange;
                % obj.Scope.VerticalOffset(chIdx) = -VRange/2 ; %Commented
                % out due to issues with variations of values when scope
                % settings are changed
    
                % following code added to keep scope range constant for
                % training
                if chIdx ==1
                    obj.Scope.VerticalRange(chIdx) = 1.12;
                    obj.Scope.VerticalOffset(chIdx) = -0.4 ;
                else
                    obj.Scope.VerticalRange(chIdx) = 2.2;
                    obj.Scope.VerticalOffset(chIdx) = -0.8 ;
                end
            end
            obj.Scope.set
            obj.Scope.startFromEdge
            pause(0.5)
        end

        function setScopeRangeGen(obj,V0) %Just sets the range to go above +/- the value inputed for general scope range setting.
            for chIdx = 1:obj.NChannel
                calibName = "KP" + chIdx + "Depth2Pd";
                kdCalib = loadVar("LatticeCalib.mat",calibName);
                if obj.IsUseCorrection
                    V0=V0*obj.CorrFactor(chIdx);
                end
                VRange = kdCalib(V0) * 1.2;
                obj.Scope.VerticalRange(chIdx) = VRange;
                obj.Scope.VerticalOffset(chIdx) = -VRange/2 ;


                if chIdx ==1
                    obj.Scope.VerticalRange(chIdx) = 1.12;
                    obj.Scope.VerticalOffset(chIdx) = -0.4 ;
                else
                    obj.Scope.VerticalRange(chIdx) = 2.2;
                    obj.Scope.VerticalOffset(chIdx) = -0.8 ;
                end
            end

            % following code added to keep scope range constant for
                % training
                
            obj.Scope.set
            obj.Scope.startFromEdge
            pause(0.5)
        end

        function getScopeSettings(obj)
            %Displays scope settings 
            %Function currently only written and tested with Siglent
            %SDS2104x in mindl

            %Run only if you have connected the Hardware with
            %obj.setHardware already.
            vobj=obj.Scope.VisaObj;
            vrange1=writeread(vobj, "CHAN1:SCAL?")
            vrange1=8*str2num(vrange1); %Scope specific conversion
            voffset1=writeread(vobj, "CHAN1:OFFS?");
            voffset1=str2num(voffset1);
            
            vrange2=writeread(vobj, "CHAN2:SCAL?")
            vrange2=8*str2num(vrange2); %Scope specific conversion
            voffset2=writeread(vobj, "CHAN2:OFFS?");
            voffset2=str2num(voffset2);

            disp(strcat("CH1 Vertical Range = ", num2str(vrange1),"; Vertical Offset = ", num2str(voffset1)));
            disp(strcat("CH2 Vertical Range = ", num2str(vrange2),"; Vertical Offset = ", num2str(voffset2)));

        end

        function UpdateKpRampDataset(obj)
            % for idx=1:2
            %     datasetlength=length(obj.Dataset(idx).KpRampParameter);
            %     A=cell2mat(obj.Dataset(idx).KpRampParameter);
            %     for ii=1:datasetlength
            %         clear Aset
            %         Aset=squeeze(A(:, ii));
            %         if length(Aset)<6
            %             Aset=[Aset;obj.RampTime];
            %             obj.Dataset(idx).KpRampParameter{ii}=Aset;
            %         end
            %     end
            % end
            % obj.Dataset(1).KpRampParameter(82:94)=[];
            % obj.Dataset(1).YRamp(82:94)=[];
            % obj.Dataset(2).KpRampParameter(82:94)=[];
            % obj.Dataset(1).YRamp(82:94)=[];
            % obj.RampTime=10e-3;
            obj.IsTraining=false;
            obj.saveObj;

        end

        function ClearKpRampDataset(obj)
            % for idx=1:2
            %     datasetlength=length(obj.Dataset(idx).KpRampParameter);
            %     A=cell2mat(obj.Dataset(idx).KpRampParameter);
            %     for ii=1:datasetlength
            %         clear Aset
            %         Aset=squeeze(A(:, ii));
            %         if length(Aset)<6
            %             Aset=[Aset;obj.RampTime];
            %             obj.Dataset(idx).KpRampParameter{ii}=Aset;
            %         end
            %     end
            % end
            % obj.Dataset(1).KpRampParameter(82:94)=[];
            % obj.Dataset(1).YRamp(82:94)=[];
            % obj.Dataset(2).KpRampParameter(82:94)=[];
            % obj.Dataset(1).YRamp(82:94)=[];
            % obj.RampTime=10e-3;
            for ii=1:2
            obj.Dataset(ii).KpRampParameter={};
            obj.Dataset(ii).YRamp={};
            obj.Dataset(ii).KpRampTrainInfo={}; % (NEW) keep records aligned with the waveforms
            end
            obj.IsTraining=false;
            obj.saveObj;

        end

        function ClearGenDataset(obj)
            
            for ii=1:2
            obj.Dataset(ii).TanhRampParameter={};
            obj.Dataset(ii).TanhRamp={};
            obj.Dataset(ii).SineModParameter={};
            obj.Dataset(ii).SineMod={};
            end
            obj.IsTraining=false;
            obj.saveObj;

        end

        function ClearKpDataset(obj)
            for ii=1:2
            obj.Dataset(ii).KpRampParameter={};
            obj.Dataset(ii).YRamp={};
            obj.Dataset(ii).KpParameter={};
            obj.Dataset(ii).Y={};
            obj.Dataset(ii).KpRampTrainInfo={}; % (NEW) keep records aligned with the waveforms
            obj.Dataset(ii).KpTrainInfo={};
            end
            obj.IsTraining=false;
            obj.saveObj;

        end

        function TrainTanhRamp(obj, InitVal, EndVal, RampTime, lowPassFreq, isPhaseFree, itercts)
            %Add params to fill the remaining waveforms
            if nargin<5
                lowPassFreq=1e3;
                sliderCt=1e4;
            else
                awgSr = obj.SamplingRateRamp;
                sliderCt=ceil(awgSr/lowPassFreq);
            end
            if nargin<6
                isPhaseFree=0;
            end
            if nargin<7
                itercts=50;
            end

            disp('ILC: gathering control voltage data for KP Ramp...')
            tStart = tic; % own stopwatch: plain tic/toc is shared and gets restarted by other code (e.g. instrument drivers)
            obj.IsTraining = true; %Allows for switching of some hardware parameters for specificness to training.
            laserPower = obj.measureLaserPower;
            %% Set parameters and scope settings

            %Should I reconsider how this is done, so that I don't have to
            %reconnect the devices if its already connected during a higher
            %level connections.
                %Maybe this is better with some transient variables that
                %tell whether something is connected or not. 
            obj.setScopeRamp;
            obj.setScopeRamp;
            % nGrid = obj.NGrid;
            % laserPower = obj.measureLaserPower;
            rampCalib = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                rampCalib{chIdx} = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            end
            ignoredPoints = obj.NIgnoredSample;
            
            awgSr = obj.SamplingRateRamp;
            obj.MainAwg.SamplingRate = [awgSr,awgSr];
            obj.MainAwg.set
            ignoredPoints = round(ignoredPoints * awgSr / obj.SamplingRateMl);

                
            obj.IsTraining=true;

            %% Training parameters
            nIter0 = itercts;        % How many times to update the waveform
            P = [0.6,0.6];
            eth0 = obj.ErrorThreshold;

            obj.setScopeRangeGen(max([InitVal,  EndVal])); %This needs to be modified, to avoid KpRampSpecificParameters

            nIter = nIter0;
            eth = eth0;

            %% Extract Target
            targetWf = cell(1,2);
            controlWfl = cell(1,2);
            isExact = [false,false];
            for chIdx = 1:obj.NChannel
                [controlWfl{chIdx},targetWfl,isExact(chIdx)] = obj.predictTanhRamp(...
                    chIdx,...
                    InitVal,...
                    EndVal,...
                    laserPower(chIdx),...
                    ~obj.IsGuessUsingOldData, ...
                    RampTime);
                targetWf{chIdx} = targetWfl.WaveformOrigin{1};
            end
            if obj.IsGuessUsingOldData && any(~isExact)
                for chIdx = 1:obj.NChannel
                    [controlWfl{chIdx},targetWfl,isExact(chIdx)] = obj.predictTanhRamp(...
                        chIdx,...
                        InitVal,...
                        EndVal,...
                        laserPower(chIdx),...
                        true,...
                        RampTime);
                    targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                end
            end
            %% Perform training
            errorHistory = cell(1,obj.NChannel);
            isConverged = zeros(1,obj.NChannel);
            for kk = 1:nIter
                if all(isConverged)
                    break
                end
                
                obj.sendAndRead(controlWfl,0.5)
                % pause(10e-3);
                % controlWfl = cell(1,2);
                for chIdx = 1:obj.NChannel 
                    %% Stop if converged
                    if isConverged(chIdx)
                        continue
                    end

                    %% Update P gain
                    if kk > 3 ...
                            && errorHistory{chIdx}(kk-1) - errorHistory{chIdx}(kk-2) > 0 ...
                            && errorHistory{chIdx}(kk-2) - errorHistory{chIdx}(kk-3) > 0
                        P(chIdx) = P(chIdx) * 0.8;
                    end

                    %% Update control voltage from error signal
                    tList = targetWf{chIdx}.StartTime : targetWf{chIdx}.TimeStep : targetWf{chIdx}.EndTime;
                    
                    [controlMl,targetMl,scopeMl] = obj.processData(chIdx,targetWf{chIdx},laserPower(chIdx),false,false,false);
                    controlMl = obj.mlWf2realWf(controlMl);
                    errorHistory{chIdx}(kk) = obj.computeErrorRaw(...
                        scopeMl(ignoredPoints+1:end - ignoredPoints),...
                        targetMl(ignoredPoints+1:end - ignoredPoints),...
                        obj.realScope2MlScope(chIdx,targetWf{chIdx}.StopValue/2,laserPower(chIdx))+1);
                    controlMl = controlMl + P(chIdx) * (targetMl - scopeMl);   
                    controlMl = max(min(controlMl, obj.VoltageRange(2)), obj.VoltageRange(1));
                    if isPhaseFree
                        [b,a] = butter(4, lowPassFreq/(awgSr/2), 'low');
                        controlMl = filtfilt(b,a,controlMl);
                    else
                        controlMl = lowpass(controlMl, lowPassFreq, awgSr);
                    end
                    controlMl = movmean(controlMl,sliderCt);
                    controlWf = InterpolatedWaveform(duration = targetWf{chIdx}.Duration,samplingRate=awgSr);
                    controlWf.TimeData = tList;
                    controlWf.SampleData = controlMl;
                    controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);

                    %% Visualization
                    figure(3523+chIdx)
                    subplot(2,1,1);
                    plot(tList*1e3, obj.mlScope2realScope(chIdx,targetMl,laserPower(chIdx)), 'k--', 'LineWidth', 1.5); hold on;
                    plot(tList*1e3, obj.mlScope2realScope(chIdx,scopeMl,laserPower(chIdx)), 'r', 'LineWidth', 1); hold off;
                    title(sprintf(['KP',num2str(chIdx),', Iteration %d: Target vs Measured Output'], kk));
                    xlabel('Time (ms)'); ylabel('Voltage (V)');
                    legend('Target', 'Measured');

                    subplot(2,1,2);
                    semilogy(1:kk, errorHistory{chIdx}(1:kk), '-o', 'LineWidth', 1.5);
                    title('RMS Error Convergence');
                    xlabel('Iteration'); ylabel('Normalized RMS Error');
                    grid on;

                    drawnow ;

                    %% Check if this channel is converged
                    if errorHistory{chIdx}(kk) < eth0
                        isConverged(chIdx) = 1;
                    end
                    if kk >= 10
                        histError = errorHistory{chIdx}(end-9:end);
                        if  std(histError) < eth0/3 || std(histError) / mean(histError) < 0.1 
                            isConverged(chIdx) = 1;
                        end
                    end
                end
            end

            %% Update dataset
            for chIdx = 1:obj.NChannel
                try
                    runIdx = numel(obj.Dataset(chIdx).TanhRampParameter) + 1;
                catch
                    runIdx = 1;
                end
                if isExact(chIdx)
                    [~,~,runIdxVal, success] = obj.findTanhRampData(chIdx,InitVal, EndVal, RampTime);
                    if success
                        runIdx=runIdxVal; %Prevents breaking if the field doesn't exist
                    end
                end
                obj.Dataset(chIdx).TanhRampParameter{runIdx} = [InitVal; EndVal; RampTime];
                obj.Dataset(chIdx).TanhRamp{runIdx} = resample(controlWfl{chIdx}.Sample,obj.SamplingRateRampSave,awgSr);
                % obj.Dataset(chIdx).XTarget{obj.RunIdx} = targetWf{chIdx}.Sample;
                % obj.Error(chIdx,runIdx) = errorHistory{chIdx}(end);
                % %Probably not set for arbitary errors yet
    
                disp("Tanh Ramp Ch " + chIdx + ", VInit = " + InitVal +" Er, V0 = " + EndVal + " Er,  RampTime = " + RampTime)
                disp("error: " + errorHistory{chIdx}(end))
            end
            % obj.RunIdx = runIdx + 1;

            obj.IsTraining = false;
            obj.saveObj
            obj.setHardware
            fprintf("Tanh ramp training took %.1f min\n", toc(tStart)/60)

        end
        

        function TrainModWaveform(obj, MeanDepth, ModFrequency, ModDepth)
            %% Set parameters
            obj.setScopeSine;
            pause(1);
            obj.setScopeSine;
            laserPower = obj.measureLaserPower;
            rampCalib = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                rampCalib{chIdx} = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            end
            ignoredPoints = obj.NIgnoredSample;
            awgSr = obj.SamplingRateAwg;

            %% Training parameters
            nIter0 = 50;        % How many times to update the waveform
            PRange = [0.6,0.6]/2;        % The "Proportional" gain range
            PFunc = @(f) (-tanh(2 * (f-100e3)/(1.2e6-100e3)) + 1) * range(PRange) + PRange(1); %Unsure how this is derived
            lowPassFreq = 10e6; % Low pass filter for the feedback
            eth0 = obj.ErrorThreshold;

            %% Main loop
            
            V0Target = MeanDepth;
            obj.setScopeRangeGen(MeanDepth+ModDepth)% (
                    
            %% Update training parameters
            % if alphaList(aa) <= 6
            %     nIter = nIter0 * 2;
            % else
            %     nIter = nIter0;
            % end
            nIter = nIter0;
            P = PFunc(ModFrequency) * ones(1,obj.NChannel);
            if ModFrequency >= 1.8e6
                eth = eth0 * 1.6;
            else
                eth = eth0;
            end

            %% Prepare target and initial control waveform guess
            targetWf = cell(1,2);
            controlWfl = cell(1,2);
            isExact = [false,false];
            nCycle = floor(obj.SineDuration * ModFrequency);
            for chIdx = 1:obj.NChannel
                [controlWfl{chIdx},targetWfl,isExact(chIdx)] = obj.predictSineMod(...
                    chIdx,...
                    MeanDepth,...
                    ModFrequency,...
                    ModDepth,...
                    nCycle,...
                    laserPower(chIdx),...
                    ~obj.IsGuessUsingOldData,...
                    0);
                targetWf{chIdx} = targetWfl.WaveformOrigin{1};
            end
                        if obj.IsGuessUsingOldData && any(~isExact)
                            for chIdx = 1:obj.NChannel
                                [controlWfl{chIdx},targetWfl,~] = obj.predictKpMod(...%%Probably breaks code here
                                    chIdx,...
                                    MeanDepth,...
                                    ModFrequency,...
                                    ModDepth,...
                                    nCycle,...
                                    laserPower(chIdx),...
                                    true,...
                                    0);
                                targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                            end
                        end
                        % if obj.IsGuessUsingOldData && all(isExact)
                        %     nIter = round(nIter/5);
                        % end

                        %% Perform training
                        errorHistory = cell(1,obj.NChannel);
                        isConverged = zeros(1,obj.NChannel);
                        for kk = 1:nIter
                            if all(isConverged)
                                break
                            end
                            obj.sendAndRead(controlWfl)
                            % controlWfl = cell(1,2);
                            for chIdx = 1:obj.NChannel 
                                %% Stop if converged
                                if isConverged(chIdx)
                                    continue
                                end

                                %% Update P gain
                                if kk > 3 ...
                                        && errorHistory{chIdx}(kk-1) - errorHistory{chIdx}(kk-2) > 0 ...
                                        && errorHistory{chIdx}(kk-2) - errorHistory{chIdx}(kk-3) > 0
                                    P(chIdx) = P(chIdx) * 0.8;
                                end

                                %% Update control voltage from error signal
                                tList = targetWf{chIdx}.StartTime : targetWf{chIdx}.TimeStep : targetWf{chIdx}.EndTime;
                                [controlMl,targetMl,scopeMl] = obj.processData(chIdx,targetWf{chIdx},laserPower(chIdx),false,false,false);
                                controlMl = obj.mlWf2realWf(controlMl);
                                errorHistory{chIdx}(kk) = obj.computeErrorRaw(...
                                    scopeMl(ignoredPoints+1:end - ignoredPoints),...
                                    targetMl(ignoredPoints+1:end - ignoredPoints),...
                                    obj.realScope2MlScope(chIdx,targetWf{chIdx}.Offset,laserPower(chIdx))+1);
                                controlMl = controlMl + P(chIdx) * (targetMl - scopeMl);
                                controlMl = lowpass(controlMl, lowPassFreq, awgSr);
                                controlMl = max(min(controlMl, obj.VoltageRange(2)), obj.VoltageRange(1));
                                controlWf = InterpolatedWaveform(duration = targetWf{chIdx}.Duration,samplingRate=awgSr);
                                controlWf.TimeData = tList;
                                controlWf.SampleData = controlMl;
                                controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);

                                %% Visualization
                                figure(3523+chIdx)
                                subplot(2,1,1);
                                plot(tList*1e6, obj.mlScope2realScope(chIdx,targetMl,laserPower(chIdx)), 'k--', 'LineWidth', 1.5); hold on;
                                plot(tList*1e6, obj.mlScope2realScope(chIdx,scopeMl,laserPower(chIdx)), 'r', 'LineWidth', 1); hold off;
                                title(sprintf(['KP',num2str(chIdx),', Iteration %d: Target vs Measured Output'], kk));
                                xlabel('Time (us)'); ylabel('Voltage (V)');
                                legend('Target', 'Measured');

                                subplot(2,1,2);
                                semilogy(1:kk, errorHistory{chIdx}(1:kk), '-o', 'LineWidth', 1.5);
                                title('RMS Error Convergence');
                                xlabel('Iteration'); ylabel('Normalized RMS Error');
                                grid on;

                                drawnow ;

                                %% Check if this channel is converged
                                if errorHistory{chIdx}(kk) < eth0
                                    isConverged(chIdx) = 1;
                                end
                                if kk >= 10
                                    histError = errorHistory{chIdx}(end-9:end);
                                    if std(histError) / mean(histError) < 0.1 || std(histError) < eth0/3
                                        isConverged(chIdx) = 1;
                                    end
                                end
                            end
                        end
                        %% Update dataset
                        for chIdx = 1:obj.NChannel
                            try
                                runIdx = numel(obj.Dataset(chIdx).SineModParameter) + 1;
                            catch
                                runIdx=1;
                            end
                            if isExact(chIdx)
                                [~,~,runIdxVal,success] = obj.findSineModData(chIdx,MeanDepth,ModFrequency,ModDepth);
                                if success
                                    runIdx=runIdxVal;
                                end
                            end
                            obj.Dataset(chIdx).SineModParameter{runIdx} = [MeanDepth;ModFrequency;ModDepth];
                            obj.Dataset(chIdx).SineMod{runIdx} = controlWfl{chIdx}.Sample;
                            % obj.Dataset(chIdx).XTarget{obj.RunIdx} = targetWf{chIdx}.Sample;
                            obj.Error(chIdx,runIdx) = errorHistory{chIdx}(end);

                            disp("KP" + chIdx + ", Depth = " + MeanDepth +" Er, f = " + ModFrequency/1e6 + " MHz, Mod Depth = " + ModDepth)
                            disp("error: " + errorHistory{chIdx}(end))
                        end
                        % obj.RunIdx = runIdx + 1;
                    
            obj.IsTraining = false;
            obj.saveObj
            obj.setHardware
        end

        % function controlWfl=getRamp(obj, chIdx, Vinit, V0, RampTime, sr)
        %     %% Somehow doesn't work, don't trust.
        % 
        %     if nargin<6
        %         sr=obj.SamplingRateAwg;
        %     end
        %     isExact = false;
        %     duration = RampTime;
        %     % targetWfl = obj.getKpRampTarget(chIdx,Vfinal,alpha,beta, duration); %Why do I need this? Just want to retrieve the waveform that's been trained.
        %     targetWfl= obj.getTanhRampTarget(chIdx,Vinit, V0, duration);
        %     targetWf = targetWfl.WaveformOrigin{1};
        %     tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
        % 
        %     %ILC method here, not gonna be adding different methods
        %                         nCut = 2500;
        %         tList = targetWf.StartTime :(1/sr) : targetWf.EndTime;
        %         % [controlVoltage,isExact] = obj.findKpRampData(chIdx,V0,alpha,beta,obj.IsInverted,targetDepth, rampTime);
        %         [controlVoltage,isExact] = obj.findTanhRampData(chIdx,Vinit,V0,RampTime);
        %         controlVoltage = resample(controlVoltage,sr,obj.SamplingRateRampSave);
        %         controlVoltage(1:nCut) = repmat(mean(controlVoltage(nCut+1:nCut*2)),1,nCut);
        %         controlVoltage(end-nCut+1:end) = repmat(mean(controlVoltage(end-nCut*2+1:end-nCut)),1,nCut);
        %         controlVoltage = controlVoltage(1:numel(tList));
        %         controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
        %         controlWf.SampleData = controlVoltage;
        %         controlWf.TimeData = tList;
        %         targetWfl.WaveformOrigin{1}.Duration = tList(end) - tList(1);
        % 
        % 
        % 
        %     controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        % end

        % function [controlWfl,targetWfl,isExact] = getMod(obj,chIdx,V0,f,alpha,beta,nCycle,laserPower,isDc,phi)
        %     % Predict control waveform from KP parameters
        %     % [~,isExact] = obj.findKpModData(chIdx,V0,f,alpha,beta);
        %     % [~,isExact] = obj.findSineModData(chIdx,V0,f,alpha,beta);
        %     isExact=0;
        %     sr = obj.SamplingRateAwg;
        %     duration = 1/f * nCycle;
        %     targetWfl = obj.getKpModTarget(chIdx,V0,f,alpha,beta,nCycle);
        %     targetWf = targetWfl.WaveformOrigin{1};
        %     if nargin == 10
        %         targetWf.Phase = phi;
        %     end
        %     if ~isreal(targetWf.Phase)
        %         warning("Wrong target phase.")
        %         targetWf.Phase = real(targetWf.Phase);
        %     end
        %     tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime;
        %     if isDc
        %         rampCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
        %         controlWfSampe = slmeval(targetWf.Sample,rampCalib);
        %         controlWf = InterpolatedWaveform(duration = duration,samplingRate=sr);
        %         controlWf.SampleData = controlWfSampe;
        %         controlWf.TimeData = tList;
        %     elseif obj.Method == "ILC"
        %         nRs = 1;
        %         % tCut = obj.IgnoredTime;
        %         [controlVoltage,isExact] = obj.findKpModData(chIdx,V0,f,alpha,beta);
        %         % controlVoltage = resample(controlVoltage,sr * nRs, sr);
        %         sr = sr * nRs;
        %         T = 1/f;
        %         nIgnoredCycle = 1;
        %         num_periods = floor(length(controlVoltage) / (T * sr));
        %         L_analysis = round(num_periods * T * sr);
        %         x_trunc = controlVoltage(1:L_analysis);
        %         t_orig = 0:1/sr:numel(controlVoltage)/sr*2;
        %         t_orig = t_orig(1:numel(controlVoltage));
        %         t_trunc = t_orig(1:L_analysis);
        %         sPerCycle = round(T * sr);
        %         x_trunc = x_trunc(sPerCycle * nIgnoredCycle + 1:end-sPerCycle * nIgnoredCycle);
        %         t_trunc = t_trunc(sPerCycle * nIgnoredCycle + 1:end-sPerCycle * nIgnoredCycle);
        %         L_analysis = numel(x_trunc);
        % 
        %         % Define how many harmonics to extract (up to Nyquist)
        %         % max_k = floor((sr/2) / f); % Divided the number of orders by ten to save time
        %         max_k = 40;
        %         ck = zeros(max_k + 1, 1); % Store complex coefficients
        % 
        %         for k = 0:max_k
        %             % Create the complex exponential basis function for this harmonic
        %             basis = exp(-1j * 2 * pi * k * f * t_trunc);
        % 
        %             % Project the signal onto the basis (The Discrete Fourier Integral)
        %             % This is the manual equivalent of the FFT at a specific frequency
        %             ck(k+1) = (1/L_analysis) * sum(x_trunc .* basis);
        %         end
        % 
        %         %% 3. Reconstruction for New Duration
        %         % tic;
        %         new_duration = (nCycle+2 * nIgnoredCycle) / f;
        %         t_new = (0:1/sr:new_duration-1/sr)';
        %         reconstructed = zeros(size(t_new));
        %         % Sum the harmonics (Synthesis)
        %         % We skip k=0 (DC) in the loop and add it separately
        %         tShift = mod(targetWf.Phase,2*pi) / 2 / pi * T;
        %         t = t_new + tShift;
        %         for k = 1:max_k
        %             % We use 2 * real(ck * exp(jwt)) to account for negative frequencies
        %             reconstructed = reconstructed + ...
        %                 2 * real(ck(k+1) * exp(1j * 2 * pi * k * f * t));
        %         end
        % 
        %         % kList = (1:max_k).';
        %         % TT = exp(1j * 2 * pi * kList * f * t.');
        %         % reconstructed = 2 * real(ck(2:max_k+1).' * TT).';
        %         % toc;
        % 
        %         % Add the DC offset (k=0)
        %         controlVoltage = reconstructed + real(ck(1));
        %         controlVoltage = resample(controlVoltage,sr/nRs,sr);
        %         sPerCycle = round(T * sr/nRs);
        %         controlVoltage = controlVoltage(sPerCycle * nIgnoredCycle + 1:end-sPerCycle*nIgnoredCycle);
        % 
        % 
        %         tList = targetWf.StartTime : targetWf.TimeStep : targetWf.EndTime * 2;
        %         tList = tList(1:numel(controlVoltage));
        %         controlWf = InterpolatedWaveform(duration = range(tList),samplingRate=sr);
        %         controlWf.SampleData = controlVoltage;
        %         controlWf.TimeData = tList;
        %         targetWfl.WaveformOrigin{1}.Duration = tList(end) - tList(1);
        %     else
        %         controlWf = obj.predictAwg(chIdx,targetWf,laserPower);
        %     end
        %     controlWfl = WaveformList("1",waveformOrigin={controlWf},samplingRate=sr);
        % end

        function controlWfl=getRampandMod(obj, chIdx, MeanDepth, RampTime, ModFrequency, ModDepth, nCycle, Phi)
            %Define a function to retrieve a waveform that ramps up the
            %lattice from 0 to MeanDepths in Er, then adds on top a
            %modulation

          if nargin<8
              Phi=0;
          end


            if nCycle > 0
                % wflMod = obj.predictSineMod(chIdx,V0,f,alpha,beta,nCycle,1,false);
                    wflMod = obj.predictSineMod(chIdx,MeanDepth,ModFrequency,ModDepth,nCycle,1,0,Phi);
            end
            wflRamp = obj.predictTanhRamp(chIdx,0, MeanDepth, 1, 0, RampTime);%(chIdx,0, MeanDepth,RampTime);
            if nCycle > 0
                rampSample = wflRamp.Sample;
                endControlVal = rampSample(end);
                tTriansient = obj.IgnoredTime * 2;
                nS = tTriansient * obj.SamplingRateAwg;
                sIdx = 1:nS;
                wfMod = wflMod.WaveformOrigin{1};
                controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1},wfMod},samplingRate = obj.SamplingRateAwg);
            else
                
                controlWfl = wflRamp;
            end
        end

        function controlWfl=getRampandModandHold(obj, chIdx, MeanDepth, RampTime, ModFrequency, ModDepth, nCycle, HoldTime, Phi, AverageHold)
            %Define a function to retrieve a waveform that ramps up the
            %lattice from 0 to MeanDepths in Er, then adds on top a
            %modulation

          if nargin<9
              Phi=0;
          end

          if nargin<10
              AverageHold=1; %Logic to average the hold waveform
          end


            if nCycle > 0
                % wflMod = obj.predictSineMod(chIdx,V0,f,alpha,beta,nCycle,1,false);
                    wflMod = obj.predictSineMod(chIdx,MeanDepth,ModFrequency,ModDepth,nCycle,1,0,Phi);
            end
            wflRamp = obj.predictTanhRamp(chIdx,0, MeanDepth, 1, 0, RampTime);%(chIdx,0, MeanDepth,RampTime);
            wflHold = obj.predictTanhRamp(chIdx, MeanDepth, MeanDepth, 1, 0, HoldTime);
            if AverageHold
            wfHoldOrigin=wflHold.WaveformOrigin{1};
            wfHoldOrigin.SampleData=ones(size(wfHoldOrigin.SampleData)).*mean(wfHoldOrigin.SampleData(5:end));
            wflHold.WaveformOrigin{1}=wfHoldOrigin;
            end
            if nCycle > 0
                rampSample = wflRamp.Sample;
                endControlVal = rampSample(end);
                tTriansient = obj.IgnoredTime * 2;
                nS = tTriansient * obj.SamplingRateAwg;
                sIdx = 1:nS;
                wfMod = wflMod.WaveformOrigin{1};
                controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1},wfMod, wflHold.WaveformOrigin{1}},samplingRate = obj.SamplingRateAwg);
            else
                
                controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1}, wflHold.WaveformOrigin{1}},samplingRate = obj.SamplingRateAwg);
            end
        end
        
        function controlWfl=getStaticInvertedLattice(obj, chIdx, nCycle)
            %Define a function to retrieve a static waveform for inverting
            %the lattice with a snapon. Admittedly not making it
            %generalized to make the waveform code writing quick for a
            %single test.
            %Ramp up to kp1=70Er, kp2=90Er over 10ms, than hold in KP1=70,
            %Kp2 snapping down to 60Er. 


            ModFrequency=2.4e6;
            ModDepth=0;

            %Retrieve inverted lattice waveform, kp1=70, kp2=60
            if chIdx==1
                MeanDepth=70;
            else
                MeanDepth=60;
            end

            if nCycle > 0
                % wflMod = obj.predictSineMod(chIdx,V0,f,alpha,beta,nCycle,1,false);
                    wflMod = obj.predictSineMod(chIdx,MeanDepth,ModFrequency,ModDepth,nCycle,1,0,0);
            end

            %Retrieve initial lattice rampup, kp1=70, kp2=90;
            if chIdx==1
                MeanDepth=70;
            else 
                MeanDepth=90;
            end
            wflRamp = obj.predictTanhRamp(chIdx,0, MeanDepth, 1, 0, 10e-3);%(chIdx,0, MeanDepth,RampTime);
            
            if nCycle > 0
                rampSample = wflRamp.Sample;
                endControlVal = rampSample(end);
                tTriansient = obj.IgnoredTime * 2;
                nS = tTriansient * obj.SamplingRateAwg;
                sIdx = 1:nS;
                wfMod = wflMod.WaveformOrigin{1};
                controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1},wfMod},samplingRate = obj.SamplingRateAwg);
            else
                
                controlWfl = WaveformList("c",waveformOrigin={wflRamp.WaveformOrigin{1}},samplingRate = obj.SamplingRateAwg);
            end
        end


        function [ind, isExact]=findDatasetIndex(obj, chIdx, datasetname, params)
            fieldnamestrings=fieldnames(obj.Dataset);
            if ~any(matches(fieldnamestrings, datasetname))

                error("Inputted Dataset name does not exist in Dataset");
            end

            A = cell2mat(obj.Dataset(chIdx).(datasetname));
            if isempty(A)
                isExact=0;
                ind=0;
                warning("Dataset was empty");
                return

            end
            Aexamp = obj.Dataset(chIdx).(datasetname){1};
            v = params;
            if ~isequal(size(Aexamp), size(v))
                error("Inputted params dimensions do not match that of dataset dimensions")
            end
            mu = mean(A, 2);
            sig = std(A, 0, 2);
            sig(sig==0) = max(mu(sig == 0),1e-20);
            A_norm = (A - mu) ./ sig;
            v_norm = (v - mu) ./ sig;
            % [~, runIdx] = min(vecnorm(A_norm - v_norm));
            d = vecnorm(A_norm-v_norm);
            runIdx = find(d == min(d), 1, 'last');
            if isempty(runIdx)
                error("can not find matching KP record")
            end
                
            ind=runIdx;

            isExact = all(v == A(:,runIdx));
        end

        %% ================= (NEW) Static reference (no modulation) =================
        function getKpRefData(obj,V0)
            % ILC training of the static reference: each beam held at the DC depth it
            % has during modulation, KP1 = alpha/2*V0 and KP2 = (1+alpha/2)*V0, so the
            % effective lattice is V0 with the same per-beam power as the mod runs.
            % One entry per (V0, alpha); alpha list follows IsOverride/AlphaListOverride
            % exactly like getKpModData. Trained on a SineDuration-long constant target
            % and extended to the mod time in predictKpRef. Uses the usual KP ramps.
            disp('ILC: gathering control voltage data for the static reference (no modulation)...')
            tStart = tic; % own stopwatch: plain tic/toc is shared and gets restarted by other code (e.g. instrument drivers)
            %% Set parameters
            obj.setScopeSine
            pause(2);
            obj.setScopeSine;
            nGrid = obj.NGrid;
            laserPower = obj.measureLaserPower;
            rampCalib = cell(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                rampCalib{chIdx} = loadVar("LatticeCalib.mat","KP" + chIdx + "Pd2Keysight");
            end
            ignoredPoints = max(obj.NIgnoredSample, round(obj.EdgeTime * obj.SamplingRateAwg)); % (NEW) edge window, see EdgeTime
            awgSr = obj.SamplingRateAwg;

            %% Training parameters (same as getKpModData)
            nIter = 50;          % How many times to update the waveform
            P0 = 0.3;            % "Proportional" gain; equals getKpModData's PFunc value
            lowPassFreq = 10e6;  % Low pass filter for the feedback
            eth0 = obj.ErrorThreshold;
            fRef = 1/obj.SineDuration; % one "cycle" of a zero-amplitude sine = constant target lasting SineDuration

            %% Main loop
            isStopAll = false; % (NEW) set when a stop after the current grid point was requested
            for vv = 1:numel(V0)
                V0Target = obj.getInitialDepthTarget(V0(vv));
                if obj.IsOverride
                    alphaList = obj.AlphaListOverride;
                else
                    alphaList = linspace(2*V0Target/V0(vv)/obj.Beta,obj.AlphaMaximum,nGrid);
                end
                for aa = 1:numel(alphaList)
                    obj.setScopeRangeKp(V0(vv),alphaList(aa))
                    P = P0 * ones(1,obj.NChannel);

                    %% Prepare target and initial control waveform guess
                    targetWf = cell(1,2);
                    controlWfl = cell(1,2);
                    isExact = [false,false];
                    for chIdx = 1:obj.NChannel
                        % beta = 0 and phi = 0: constant target at this beam's DC depth
                        targetWfl = obj.getKpModTarget(chIdx,V0(vv),fRef,alphaList(aa),0,1,0);
                        targetWf{chIdx} = targetWfl.WaveformOrigin{1};
                        tList = targetWf{chIdx}.StartTime : targetWf{chIdx}.TimeStep : targetWf{chIdx}.EndTime;
                        [oldY,isExact(chIdx)] = obj.findKpRefData(chIdx,V0(vv),alphaList(aa),false);
                        if obj.IsGuessUsingOldData && isExact(chIdx) && numel(oldY) == numel(tList)
                            guess = oldY;
                        else
                            guess = slmeval(targetWf{chIdx}.Sample,rampCalib{chIdx}); % static calibration
                        end
                        controlWf = InterpolatedWaveform(duration = targetWf{chIdx}.Duration,samplingRate=awgSr);
                        controlWf.SampleData = guess;
                        controlWf.TimeData = tList;
                        controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);
                    end

                    %% Perform training (same loop as getKpModData)
                    errorHistory = cell(1,obj.NChannel);
                    isConverged = zeros(1,obj.NChannel);
                    % (NEW) best measured shot per channel: its waveform and scope trace are what get saved
                    bestErr = inf(1,obj.NChannel);
                    bestIter = zeros(1,obj.NChannel);
                    bestControlWfl = controlWfl;
                    bestTrace = cell(1,obj.NChannel);
                    tListSave = cell(1,obj.NChannel);
                    for kk = 1:nIter
                        if all(isConverged)
                            break
                        end
                        obj.sendAndRead(controlWfl)
                        for chIdx = 1:obj.NChannel
                            if isConverged(chIdx)
                                continue
                            end

                            %% Update P gain
                            if kk > 3 ...
                                    && errorHistory{chIdx}(kk-1) - errorHistory{chIdx}(kk-2) > 0 ...
                                    && errorHistory{chIdx}(kk-2) - errorHistory{chIdx}(kk-3) > 0
                                P(chIdx) = P(chIdx) * 0.8;
                            end

                            %% Update control voltage from error signal
                            tList = targetWf{chIdx}.StartTime : targetWf{chIdx}.TimeStep : targetWf{chIdx}.EndTime;
                            [controlMl,targetMl,scopeMl] = obj.processData(chIdx,targetWf{chIdx},laserPower(chIdx),false,false,false);
                            scopeMlRaw = scopeMl;                      % (NEW) unfiltered, for the saved trace
                            scopeMl = obj.filterScope(scopeMl,awgSr);  % (NEW) optional low-pass (IsFilterError) before error and update
                            controlMl = obj.mlWf2realWf(controlMl);
                            errorHistory{chIdx}(kk) = obj.computeErrorRaw(...
                                scopeMl(ignoredPoints+1:end - ignoredPoints),...
                                targetMl(ignoredPoints+1:end - ignoredPoints),...
                                obj.realScope2MlScope(chIdx,targetWf{chIdx}.Offset,laserPower(chIdx))+1);
                            if errorHistory{chIdx}(kk) < bestErr(chIdx)    % (NEW) remember the best measured shot
                                bestErr(chIdx) = errorHistory{chIdx}(kk);
                                bestIter(chIdx) = kk;
                                bestControlWfl{chIdx} = controlWfl{chIdx}; % the waveform just measured
                                bestTrace{chIdx} = obj.mlScope2realScope(chIdx,scopeMlRaw,laserPower(chIdx));
                            end
                            controlMl = controlMl + P(chIdx) * (targetMl - scopeMl);
                            controlMl = lowpass(controlMl, lowPassFreq, awgSr);
                            controlMl = max(min(controlMl, obj.VoltageRange(2)), obj.VoltageRange(1));
                            controlWf = InterpolatedWaveform(duration = targetWf{chIdx}.Duration,samplingRate=awgSr);
                            controlWf.TimeData = tList;
                            controlWf.SampleData = controlMl;
                            controlWfl{chIdx} = WaveformList("1",waveformOrigin={controlWf},samplingRate=awgSr);

                            %% Visualization
                            if obj.isPlotIteration(kk) % (NEW) PlotEvery
                                obj.selectFigure(3523+chIdx); % (NEW) select without raising the window
                                subplot(2,1,1);
                                plot(tList*1e6, obj.mlScope2realScope(chIdx,targetMl,laserPower(chIdx)), 'k--', 'LineWidth', 1.5); hold on;
                                plot(tList*1e6, obj.mlScope2realScope(chIdx,scopeMl,laserPower(chIdx)), 'r', 'LineWidth', 1); hold off;
                                title(sprintf(['KP',num2str(chIdx),' reference, Iteration %d: Target vs Measured Output'], kk));
                                xlabel('Time (us)'); ylabel('Voltage (V)');
                                legend('Target', 'Measured');

                                subplot(2,1,2);
                                semilogy(1:kk, errorHistory{chIdx}(1:kk), '-o', 'LineWidth', 1.5);
                                title('RMS Error Convergence');
                                xlabel('Iteration'); ylabel('Normalized RMS Error');
                                grid on;

                                drawnow ;
                            end

                            tListSave{chIdx} = tList;

                            %% Check if this channel is converged
                            if errorHistory{chIdx}(kk) < eth0
                                isConverged(chIdx) = 1;
                            end
                            if kk >= 10
                                histError = errorHistory{chIdx}(end-9:end);
                                if std(histError) / mean(histError) < 0.1 || std(histError) < eth0/3
                                    isConverged(chIdx) = 1;
                                end
                            end
                            if kk - bestIter(chIdx) >= obj.NPatience   % (NEW) noise floor: no new best for NPatience shots
                                isConverged(chIdx) = 1;
                            end
                        end
                    end

                    %% Update dataset (an exact key is overwritten, otherwise appended)
                    for chIdx = 1:obj.NChannel
                        [~,isEx,idx] = obj.findKpRefData(chIdx,V0(vv),alphaList(aa),false);
                        if isEx
                            runIdx = idx;
                        elseif isfield(obj.Dataset,'KpRefParameter') && iscell(obj.Dataset(chIdx).KpRefParameter)
                            runIdx = numel(obj.Dataset(chIdx).KpRefParameter) + 1;
                        else
                            runIdx = 1;
                        end
                        obj.setDatasetCell(chIdx,"KpRefParameter",runIdx,[V0(vv);alphaList(aa)]);
                        obj.setDatasetCell(chIdx,"KpRef",runIdx,bestControlWfl{chIdx}.Sample);
                        obj.setDatasetCell(chIdx,"KpRefResults",runIdx,bestTrace{chIdx}); % scope trace of the saved (best) waveform [V]
                        obj.setDatasetCell(chIdx,"KpRefResultsTimeList",runIdx,tListSave{chIdx});
                        info = obj.makeTrainInfo(bestErr(chIdx));
                        info.BestIteration = bestIter(chIdx);
                        info.NIterations = numel(errorHistory{chIdx});
                        info.IsFilterError = obj.IsFilterError;
                        obj.setDatasetCell(chIdx,"KpRefTrainInfo",runIdx,info);

                        disp("KP" + chIdx + " reference, V0 = " + V0(vv) + " Er, alpha = " + alphaList(aa))
                        disp("error: " + bestErr(chIdx) + " (best, iteration " + bestIter(chIdx) + " of " + numel(errorHistory{chIdx}) + ")")
                    end
                    % (NEW) progress callback; stop here if a stop after this grid point was requested
                    s = struct('Stage',"ref",'V0',V0(vv),'Alpha',alphaList(aa),'F',NaN,'Error',bestErr);
                    if obj.afterTrainingPoint(s)
                        isStopAll = true;
                        break
                    end
                end
                if isStopAll, break, end
            end
            obj.saveObj
            obj.setHardware
            fprintf("Reference training took %.1f min\n", toc(tStart)/60)
        end

        function [controlVoltage,isExact,runIdx] = findKpRefData(obj,chIdx,V0,alpha,isErrorIfMissing)
            % Nearest trained reference entry for [V0; alpha] (newest copy wins, like the
            % other lookups). With isErrorIfMissing = false, returns [] if none exist.
            if nargin < 5
                isErrorIfMissing = true;
            end
            controlVoltage = [];
            isExact = false;
            runIdx = 0;
            if ~isfield(obj.Dataset,'KpRefParameter') || isempty(obj.Dataset(chIdx).KpRefParameter)
                if isErrorIfMissing
                    error("KpPredistortion:noReference","No static reference training found for KP%d. Run kpp.getKpRefData(V0) first.",chIdx)
                end
                return
            end
            A = cell2mat(obj.Dataset(chIdx).KpRefParameter);
            v = [V0;alpha];
            mu = mean(A, 2);
            sig = std(A, 0, 2);
            sig(sig==0) = max(mu(sig == 0),1e-20);
            A_norm = (A - mu) ./ sig;
            v_norm = (v - mu) ./ sig;
            d = vecnorm(A_norm-v_norm);
            runIdx = find(d == min(d), 1, 'last');
            controlVoltage = obj.Dataset(chIdx).KpRef{runIdx};
            isExact = all(v == A(:,runIdx));
        end

        function level = refLevel(obj,y) %#ok<INUSL>
            % DC control level of a trained reference waveform: mean over its steady part
            % (skips the first 25%, where the ILC compensates the turn-on, and the last 10%)
            y = y(:);
            n = numel(y);
            level = mean(y(floor(0.25*n)+1:ceil(0.9*n)));
        end

        function ClearKpRefDataset(obj)
            for ii=1:2
                obj.Dataset(ii).KpRefParameter={};
                obj.Dataset(ii).KpRef={};
                obj.Dataset(ii).KpRefResults={};
                obj.Dataset(ii).KpRefResultsTimeList={};
                obj.Dataset(ii).KpRefTrainInfo={};
            end
            obj.IsTraining=false;
            obj.saveObj;
        end

        %% ================= (NEW) Beam timing between KP1 and KP2 =================
        function nDelay = alignDelaySamples(obj,chIdx,targetWf,scopeSr)
            % Scope-sample delay processData uses to line the scope trace up with the AWG
            % waveform (moved here unchanged so the beam-timing code uses the same number).
            % Note: isfield is false for waveform objects, so in practice f = FrequencyRange(1).
            if isfield(targetWf,"Frequency")
                f = targetWf.Frequency;
            else
                f = obj.FrequencyRange(1);
            end
            delay = obj.DelayFunc{chIdx}(f);
            nDelay = round(delay * scopeSr / obj.SamplingRateScope);
        end

        function dt = measureBeamTiming(obj,f,nAlign,nWf,targetPhase)
            % KP1 - KP2 timing of the light [s] from the raw scope traces of the last shot
            % (positive = KP1 later). Least-squares fit of the fundamental at f over the
            % window where both waveforms play, corrected for each target's own phase.
            % Reads obj.Scope.Sample only; does not talk to the hardware.
            scopeSr = obj.Scope.SamplingRate;
            x = obj.Scope.Sample;
            nEdge = round(2 * obj.IgnoredTime * scopeSr);
            i0 = max(nAlign) + nEdge + 1;
            i1 = min(min(nAlign) + nWf - nEdge, size(x,2));
            if i1 - i0 < 2 * scopeSr / f
                dt = NaN;
                return
            end
            w = 2*pi*f;
            t = (i0:i1).' / scopeSr;
            A = [ones(size(t)), cos(w*t), sin(w*t)];
            tau = zeros(1,2);
            for ch = 1:2
                c = A \ double(x(ch,i0:i1)).';
                theta = atan2(c(2), c(3));             % y = a + R*sin(w*t + theta)
                tau(ch) = (targetPhase(ch) - theta) / w;
            end
            dt = angle(exp(1i*w*(tau(1) - tau(2)))) / w; % wrapped to +-T/2
        end

        function printBeamTiming(obj,f,beamTiming,alignDelay)
            dAlign = (alignDelay(1) - alignDelay(end)) * 1e9;
            if obj.IsAlignBeamTiming
                note = "removed in predictKpMod";
            else
                note = "NOT removed: IsAlignBeamTiming = false";
            end
            fprintf("Beam timing KP1-KP2 @ %.3g MHz: %.1f ns on scope, %.1f ns from alignment delays (%s)\n",...
                f/1e6, beamTiming*1e9, dAlign, note);
        end

        function s = getBeamShift(obj,chIdx,runIdx)
            % Time shift [s] for this channel's mod reconstruction so its light lines up
            % with KP2 (the reference channel). 0 if the entry has no timing record.
            s = 0;
            info = obj.getDatasetCell(chIdx,"KpTrainInfo",runIdx);
            if ~(isstruct(info) && isfield(info,'AlignDelay'))
                return
            end
            a = info.AlignDelay;
            if numel(a) ~= obj.NChannel || any(~isfinite(a))
                return
            end
            s = a(chIdx) - a(obj.NChannel);
            if abs(s) > 500e-9
                st = warning('off','backtrace');
                warning('KpPredistortion:beamShift','KP%d: beam timing shift of %.0f ns looks unphysical, not applied. Check measureDelay.',chIdx,s*1e9);
                warning(st);
                s = 0;
            end
        end

        function dt = checkKpTiming(obj,V0,f,alpha,beta)
            % Hardware check of the beam timing as kpControl produces it: plays the
            % predictKpMod segments (experiment phases, beam-timing shift included) for
            % one SineDuration and prints the KP1 - KP2 timing of the light. Expect ~0 ns
            % for waveforms trained with the timing record. Run setHardware and
            % measureDelay first, as for training.
            if nargin < 5
                beta = obj.Beta;
            end
            obj.setScopeSine
            pause(2);
            obj.setScopeSine;
            obj.setScopeRangeKp(V0,alpha)
            nCycle = floor(obj.SineDuration * f);
            wfl = cell(1,obj.NChannel);
            ph = zeros(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                [wfl{chIdx},targetWfl] = obj.predictKpMod(chIdx,V0,f,alpha,beta,nCycle,1,false);
                ph(chIdx) = targetWfl.WaveformOrigin{1}.Phase;
            end
            obj.sendAndRead(wfl)
            scopeSr = obj.Scope.SamplingRate;
            nAlign = zeros(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                nAlign(chIdx) = obj.alignDelaySamples(chIdx,targetWfl.WaveformOrigin{1},scopeSr);
            end
            nWf = round(numel(wfl{1}.Sample) / obj.SamplingRateAwg * scopeSr);
            dt = obj.measureBeamTiming(f,nAlign,nWf,ph);
            fprintf("KP1-KP2 timing of the predicted mod waveforms @ %.3g MHz: %.1f ns\n", f/1e6, dt*1e9);
        end

        function r = checkKpPulse(obj,V0,alpha,beta,rampTime,pulseTime,pulseDepth,isApply)
            % (NEW) Hardware check of the lattice pulse with the levels predictKp uses: the
            % mod is replaced by a 10 us hold at the trained end-of-mod levels (trained ramp
            % end values, as "hold before mod"), then
            %   KP2 -> pulse level (trained or calibration, see IsTrainedPulseLevel) while KP1
            %   holds, then both off (KP1's turn-off moved by the current PulseSkew)
            % Measures on the scope:
            %   r.Er          [KP1 hold, KP2 before, KP2 pulse] estimated from the PD [Er]
            %   r.EffDepth    measured V_KP2 - V_KP1 during the pulse [Er] (requested: pulseDepth)
            %   r.Ratio       measured / calibration PD for the same three levels
            %   r.OnSkew      KP1 - KP2 turn-on timing (both switched on in the same AWG
            %                 sample): the raw light delay between the beams [s]
            %   r.Residual    KP1 - KP2 turn-off timing left with the current correction [s]
            %                 (5 ns AWG steps, so |residual| <= 2.5 ns is ideal)
            %   r.Skew        suggested PulseSkew = applied + residual [s]
            %   r.PulseWidth  KP2 pulse between its half-way points [s]
            % PD levels are compared with the calibration in absolute volts, as in training;
            % Er estimates assume the (linear) calibration around each level.
            % Uses IsInverted and InitialDepth as set on the object (as kpControl does).
            % isApply = true sets obj.PulseSkew = r.Skew (saved with the object by saveObj).
            % Run setHardware (and measureDelay) first, as for training.
            if nargin < 8
                isApply = false;
            end
            obj.IsTraining = false; % lookups at the AWG rate, as in the experiment
            sr = obj.SamplingRateAwg;
            tPre = 5e-6; tHold = 10e-6; tPost = 20e-6;
            nPre = round(tPre*sr); nHold = round(tHold*sr); nPost = round(tPost*sr);
            info = cell(1,obj.NChannel);
            wfl = cell(1,obj.NChannel);
            preLevel = zeros(1,obj.NChannel);
            for chIdx = 1:obj.NChannel
                info{chIdx} = obj.getKpPulseInfo(chIdx,V0,alpha,beta,false,1,pulseTime,pulseDepth);
                [preLevel(chIdx),src] = obj.getKpEndLevel(chIdx,V0,alpha,beta,rampTime,false);
                if chIdx == 1
                    info{1}.Level = preLevel(1);
                    info{1}.LevelSource = src;
                end
                q = info{chIdx};
                x = [repmat(q.OffLevel,nPre,1); repmat(preLevel(chIdx),nHold,1); ...
                    repmat(q.Level,q.NOn,1); repmat(q.OffLevel,nPost + q.NPulse - q.NOn,1)];
                wfl{chIdx} = WaveformList("pulse",waveformOrigin={obj.makeSampleWaveform(x)},samplingRate=sr);
            end
            q = info{end};
            % (FIX) the shift actually played is a whole number of AWG samples (e.g. 18 ns ->
            % 4 samples = 20 ns), so the suggestion must build on that, not on the nominal skew
            applied = info{1}.NShift / sr;
            delayMax = 5e-6;
            if ~isempty(obj.DelayTimeEstimated)
                delayMax = max([obj.DelayTimeEstimated(:); delayMax]);
            end
            need = tPre + tHold + q.PulseTime + tPost + delayMax + 5e-6;
            obj.resetScopeState();
            obj.setScopeWindow(need);
            pause(1);
            obj.setScopeWindow(need);
            % (FIX) the first shot after the instruments are (re)set can come back empty:
            % repeat (up to 3 shots) until both beams are seen
            expAmp = [obj.calibPdAbs(1,q.EndDepth(1)) - obj.calibPdAbs(1,0), ...
                obj.calibPdAbs(2,q.EndDepth(2)) - obj.calibPdAbs(2,0)];
            for attempt = 1:3
                obj.sendAndRead(wfl)
                if obj.pulseSeen([1 2],tPre,expAmp)
                    break
                end
                pause(0.5)
            end

            scopeSr = obj.Scope.SamplingRate;
            X = double(obj.Scope.Sample);
            t = (0:size(X,2)-1) / scopeSr;
            us = round(1e-6 * scopeSr);                % scope samples per us
            nBase = round(0.8 * tPre * scopeSr);      % before any light can arrive
            depths = [q.EndDepth(1), q.EndDepth(2), q.PulseDepths(2)];   % KP1 hold, KP2 before, KP2 pulse
            chOf = [1 2 2];
            meas = nan(1,3);
            r = struct('Er',nan(1,3),'EffDepth',NaN,'Ratio',nan(1,3),'OnSkew',NaN,'Residual',NaN,'Skew',NaN, ...
                'Applied',applied,'SkewNominal',q.Skew,'NShift',info{1}.NShift,'SkewSource',q.SkewSource,'TurnOn',nan(1,2),'TurnOff',nan(1,2), ...
                'PulseStart',NaN,'PulseWidth',NaN,'Levels',[preLevel(1), preLevel(2), q.Level], ...
                'LevelSource',[info{1}.LevelSource, q.LevelSource],'Depths',depths);
            vPlot = nan(obj.NChannel,size(X,2));
            for chIdx = 1:obj.NChannel
                v = movmean(X(chIdx,:),5);            % 5 ns smoothing, well inside the PD bandwidth
                base = median(v(1:nBase));
                vPlot(chIdx,:) = v;
                expHold = obj.calibPdAbs(chIdx,q.EndDepth(chIdx));
                iOn = find(v > base + 0.5*(expHold - base), 1, 'first');
                if isempty(iOn) || expHold <= base
                    obj.kpWarning("KpPredistortion:pulseNotSeen","KP%d: beam not seen on the scope.",chIdx);
                    continue
                end
                w = (iOn + us) : min(numel(v), iOn + round((tHold - 1e-6)*scopeSr));
                holdLvl = median(X(chIdx,w));
                meas(chIdx) = holdLvl;                 % KP1 hold / KP2 before
                r.TurnOn(chIdx) = obj.crossTime(t,v,base + 0.5*(holdLvl - base),iOn - us,iOn + us,"up");
                iPulse = iOn + round(tHold*scopeSr);  % where the pulse starts (approximately)
                nP = round(q.PulseTime*scopeSr);
                lvlBefore = holdLvl;
                if chIdx == 2
                    wp = (iPulse + round(0.3*nP)) : (iPulse + max(round(0.7*nP), round(0.3*nP)));
                    pulseLvl = median(X(2,wp));
                    meas(3) = pulseLvl;
                    dirn = "up";
                    if pulseLvl < holdLvl, dirn = "down"; end
                    r.PulseStart = obj.crossTime(t,v,(holdLvl + pulseLvl)/2,iPulse - us,iPulse + nP,dirn);
                    lvlBefore = pulseLvl;
                end
                r.TurnOff(chIdx) = obj.crossTime(t,v,base + 0.5*(lvlBefore - base),iPulse - us,numel(v),"lastdown");
            end
            for m = 1:3
                tgt = obj.calibPdAbs(chOf(m),depths(m));
                pd0 = obj.calibPdAbs(chOf(m),0);
                r.Ratio(m) = meas(m) / tgt;
                r.Er(m) = depths(m) * (meas(m) - pd0) / (tgt - pd0);
            end
            r.EffDepth = r.Er(3) - r.Er(1);
            r.OnSkew = r.TurnOn(1) - r.TurnOn(2);
            r.Residual = r.TurnOff(1) - r.TurnOff(2);
            r.Skew = applied + r.Residual;
            r.PulseWidth = r.TurnOff(2) - r.PulseStart;

            t0 = r.PulseStart;
            if ~isfinite(t0), t0 = r.TurnOff(2) - q.PulseTime; end
            if ~isfinite(t0), t0 = 0; end
            % Two y axes: KP1 left, KP2 right. KP1's PD gives about half of KP2's volts per Er,
            % so the left axis spans 0.5x the right one and both beams look alike in size.
            % Dotted horizontal lines: calibration targets; dashed vertical lines: each
            % beam's 50% turn-off time.
            figure(9620); clf
            ax = gca;
            cols = [0.10 0.35 0.75; 0.85 0.33 0.10];
            tl = (t - t0)*1e6;
            xl = [-2, q.PulseTime*1e6 + 2];
            h = gobjects(1,2);
            for chIdx = 1:obj.NChannel
                if chIdx == 1, yyaxis(ax,'left'); else, yyaxis(ax,'right'); end
                hold(ax,'on')
                h(chIdx) = plot(ax,tl,vPlot(chIdx,:),'-','Color',cols(chIdx,:),'DisplayName',"KP" + chIdx);
                for m = find(chOf == chIdx)
                    yline(ax,obj.calibPdAbs(chIdx,depths(m)),':','Color',cols(chIdx,:),'HandleVisibility','off');
                end
                if isfinite(r.TurnOff(chIdx))
                    xline(ax,(r.TurnOff(chIdx) - t0)*1e6,'--','Color',cols(chIdx,:),'HandleVisibility','off');
                end
                ylabel(ax,"KP" + chIdx + " PD [V]",'Interpreter','none');
                ax.YAxis(chIdx).Color = cols(chIdx,:);
            end
            inView = tl >= xl(1) & tl <= xl(2);
            top2 = max([vPlot(2,inView), obj.calibPdAbs(2,depths(3)), obj.calibPdAbs(2,depths(2))]);
            if isfinite(top2) && top2 > 0
                lim2 = [-0.1*top2, 1.15*top2];
                yyaxis(ax,'right'); ylim(ax,lim2);
                yyaxis(ax,'left');  ylim(ax,0.5*lim2);
            end
            % plain text labels (Interpreter none: works whatever the default interpreter is)
            xlabel(ax,"t - KP2 pulse start [us]  (dotted: calibration targets, dashed: 50% turn-off)",'Interpreter','none');
            legend(ax,h(isgraphics(h)),'Interpreter','none','Location','northeast'); grid(ax,'on')
            title(ax,{sprintf("Pulse check: %.4g ns pulse, effective depth %+.4g Er (V_KP2 - V_KP1)",q.PulseTime*1e9,pulseDepth), ...
                sprintf("KP1 holds %.4g Er;  KP2 %.4g Er (end of mod) -> %.4g Er (pulse)",depths(1),depths(2),depths(3))}, ...
                'Interpreter','none');
            xlim(ax,xl); hold(ax,'off')

            fprintf("Pulse check, %.4g ns at %+.4g Er effective (KP1 %s, KP2 pulse %s):\n", ...
                q.PulseTime*1e9,pulseDepth,info{1}.LevelSource,q.LevelSource);
            fprintf("  KP1 hold:    %.4g Er asked, ~%.4g Er measured (PD/calibration %.4f)\n",depths(1),r.Er(1),r.Ratio(1));
            fprintf("  KP2 before:  %.4g Er asked, ~%.4g Er measured (PD/calibration %.4f)\n",depths(2),r.Er(2),r.Ratio(2));
            fprintf("  KP2 pulse:   %.4g Er asked, ~%.4g Er measured (PD/calibration %.4f)\n",depths(3),r.Er(3),r.Ratio(3));
            fprintf("  Effective during the pulse: ~%+.4g Er (asked %+.4g Er)\n",r.EffDepth,pulseDepth);
            fprintf("  KP2 pulse width (half-way points) %.1f ns\n",r.PulseWidth*1e9);
            fprintf("  KP1-KP2 turn-on (no correction) %.1f ns; turn-off %.1f ns with %.1f ns applied (%s)\n", ...
                r.OnSkew*1e9, r.Residual*1e9, applied*1e9, q.SkewSource);
            fprintf("  Suggested PulseSkew = %.1f ns\n", r.Skew*1e9);
            if q.PulseTime < 0.6e-6
                fprintf("  Note: short pulse - the KP2 level is read from its middle and may not have settled.\n");
            end
            if isApply
                if isfinite(r.Skew)
                    obj.PulseSkew = r.Skew;
                    fprintf("  PulseSkew set to %.1f ns (saveObj to use it in kpControl).\n", r.Skew*1e9);
                else
                    obj.kpWarning("KpPredistortion:pulseSkewNaN","Turn-off edges not found on both channels: PulseSkew not changed.");
                end
            end
        end

        function pd = calibPdAbs(obj,chIdx,depth)
            % (NEW) Calibrated PD voltage [V] for a depth [Er] of beam chIdx (absolute, the
            % training targets' convention)
            d = depth;
            if obj.IsUseCorrection
                d = d * obj.CorrFactor(chIdx);
            end
            kdCalib = loadVar("LatticeCalib.mat","KP" + chIdx + "Depth2Pd");
            pd = kdCalib(d);
        end

        function getKpPulseData(obj,V0,pulseDepths)
            % (NEW) Option 3: ILC training of KP2's DC pulse levels. For every V0 and alpha
            % of the usual grid (IsOverride / AlphaListOverride as getKpRefData) and every
            % effective pulse depth A in pulseDepths [Er], KP2 must reach v1 + A, where v1
            % is KP1's depth at the end of the mod (current IsInverted / InitialDepth) or of
            % the static reference. Those KP2 depths are trained (trainKpPulseLevels), stored
            % in Dataset(2).KpPulse*, and used by predictKp when IsTrainedPulseLevel is on.
            % Run once per inversion setting used. Saves the object at the end.
            [depths,requests] = obj.getKpPulseDepths(V0,pulseDepths);
            obj.trainKpPulseLevels(depths,requests);
        end

        function [depths,requests] = getKpPulseDepths(obj,V0,pulseDepths)
            % (NEW) KP2 depths [Er] needed for the pulses (see getKpPulseData), sorted and
            % unique, and for each one the settings that need it (requests{k}: struct array
            % with V0, Alpha, Beta, Vi, IsInverted, IsReference, PulseDepth; Vi and IsInverted
            % are NaN for the reference, whose end depth does not depend on them).
            allD = zeros(1,0);
            allR = obj.makePulseRequest([],[],[],[],[],[],[]);
            for vv = 1:numel(V0)
                V0Target = obj.getInitialDepthTarget(V0(vv));
                if obj.IsOverride
                    alphaList = obj.AlphaListOverride;
                else
                    alphaList = linspace(2*V0Target/V0(vv)/obj.Beta,obj.AlphaMaximum,obj.NGrid);
                end
                for aa = 1:numel(alphaList)
                    v1Mod = obj.getKpEndDepth(V0(vv),alphaList(aa),obj.Beta,false);
                    v1Ref = obj.getKpEndDepth(V0(vv),alphaList(aa),obj.Beta,true);
                    for A = pulseDepths(:).'
                        allD(end+1) = v1Mod + A; %#ok<AGROW>
                        allR(end+1) = obj.makePulseRequest(V0(vv),alphaList(aa),obj.Beta,V0Target,double(obj.IsInverted),false,A); %#ok<AGROW>
                        allD(end+1) = v1Ref + A; %#ok<AGROW>
                        allR(end+1) = obj.makePulseRequest(V0(vv),alphaList(aa),obj.Beta,NaN,NaN,true,A); %#ok<AGROW>
                    end
                end
            end
            isNeg = allD < 0;
            if any(isNeg)
                obj.kpWarning("KpPredistortion:pulseDepthNegative","%d KP2 depths below 0 Er skipped (pulse depth more negative than KP1's depth).",nnz(isNeg));
                allD = allD(~isNeg); allR = allR(~isNeg);
            end
            [depths,~,ic] = unique(round(allD,6));
            requests = cell(1,numel(depths));
            for k = 1:numel(depths)
                requests{k} = allR(ic == k);
            end
        end

        function r = makePulseRequest(~,V0,alpha,beta,Vi,isInverted,isReference,pulseDepth)
            % (NEW) One record of the settings that need a trained KP2 pulse depth
            % (empty struct array when called with empty inputs)
            if isempty(V0)
                r = struct('V0',{},'Alpha',{},'Beta',{},'Vi',{},'IsInverted',{},'IsReference',{},'PulseDepth',{});
                return
            end
            r = struct('V0',V0,'Alpha',alpha,'Beta',beta,'Vi',Vi,'IsInverted',isInverted, ...
                'IsReference',logical(isReference),'PulseDepth',pulseDepth);
        end

        function r = mergePulseRequests(obj,a,b)
            % (NEW) Union of two request lists (same settings listed once)
            if ~isstruct(a) || isempty(a), a = obj.makePulseRequest([],[],[],[],[],[],[]); end
            if ~isstruct(b) || isempty(b), b = obj.makePulseRequest([],[],[],[],[],[],[]); end
            r = [a(:); b(:)].';
            if isempty(r), return, end
            key = arrayfun(@(x) sprintf('%.6g|%.6g|%.6g|%.6g|%.6g|%d|%.6g',x.V0,x.Alpha,x.Beta,x.Vi, ...
                x.IsInverted,x.IsReference,x.PulseDepth),r,'UniformOutput',false);
            [~,ia] = unique(key,'stable');
            r = r(ia);
        end

        function trainKpPulseLevels(obj,depths,requests)
            % (NEW) ILC of KP2's constant level for each depth [Er] in depths. Each shot: KP1
            % off, KP2 off -> level u for PulseTrainWindow(2) + 2 us -> off. The PD level
            % averaged over PulseTrainWindow after KP2's turn-on edge is compared with the
            % calibration target (absolute PD volts, as all training targets) and u is
            % updated with the local slope of the calibration (Newton step, gain 0.8).
            % Stops at |error| < ErrorThreshold (relative), after NPatience shots without a
            % new best, or after 20 shots; the best level is stored. Starts from the stored
            % level when IsGuessUsingOldData, otherwise from the calibration.
            if nargin < 3
                requests = cell(1,numel(depths));   % trained by depth only: no record of who needs it
            end
            disp('ILC: training KP2 pulse levels...')
            tStart = tic;
            sr = obj.SamplingRateAwg;
            win = obj.PulseTrainWindow;
            tPre = 5e-6; tPlat = win(2) + 2e-6; tPost = 10e-6;
            nPre = round(tPre*sr); nPlat = round(tPlat*sr); nPost = round(tPost*sr);
            off = obj.VoltageRange(1);
            x1 = repmat(off,nPre + nPlat + nPost,1);
            wfl1 = WaveformList("pulseKP1",waveformOrigin={obj.makeSampleWaveform(x1)},samplingRate=sr);
            delayMax = 5e-6;
            if ~isempty(obj.DelayTimeEstimated)
                delayMax = max([obj.DelayTimeEstimated(:); delayMax]);
            end
            need = tPre + tPlat + tPost + delayMax + 5e-6;
            obj.resetScopeState();
            obj.setScopeWindow(need);
            pause(1);
            obj.setScopeWindow(need);
            nIter = 20;
            gain = 0.8;
            eth = obj.ErrorThreshold;
            for dd = 1:numel(depths)
                D = depths(dd);
                target = obj.calibPdAbs(2,D);
                uCal = obj.staticLevelRaw(2,D);
                [uOld,isEx,idxOld] = obj.findKpPulseLevel(D,false);
                if obj.IsGuessUsingOldData && isEx
                    u = uOld;
                else
                    u = uCal;
                end
                u = min(max(u,obj.VoltageRange(1)),obj.VoltageRange(2));
                errHist = zeros(1,0);
                best = Inf; uBest = u; pdBest = NaN; kBest = 0;
                for kk = 1:nIter
                    x2 = [repmat(off,nPre,1); repmat(u,nPlat,1); repmat(off,nPost,1)];
                    wfl2 = WaveformList("pulseKP2",waveformOrigin={obj.makeSampleWaveform(x2)},samplingRate=sr);
                    for attempt = 1:3   % (FIX) first shot after a reset can come back empty
                        obj.sendAndRead({wfl1,wfl2})
                        if obj.pulseSeen(2,tPre,target - obj.calibPdAbs(2,0))
                            break
                        end
                        pause(0.5)
                    end
                    [pd,trace,tTrace,iWin] = obj.measurePulsePlateau(2,tPre,win);
                    err = (pd - target) / target;
                    errHist(end+1) = abs(err); %#ok<AGROW>
                    if abs(err) < best
                        best = abs(err); uBest = u; pdBest = pd; kBest = kk;
                    end
                    if obj.isPlotIteration(kk)
                        obj.selectFigure(9630);
                        subplot(2,1,1);
                        plot(tTrace*1e6,trace,'r'); hold on
                        yline(target,'k--');
                        if ~isempty(iWin), xline(tTrace(iWin([1 end]))*1e6,'k:'); end
                        hold off
                        title(sprintf("KP2 pulse level %.4g Er, iteration %d: u = %.5g V",D,kk,u),'Interpreter','none');
                        xlabel("Time (us)",'Interpreter','none'); ylabel("PD (V)",'Interpreter','none');
                        subplot(2,1,2);
                        semilogy(1:kk,errHist,'-o'); grid on
                        xlabel("Iteration",'Interpreter','none'); ylabel("|relative error|",'Interpreter','none');
                        drawnow
                    end
                    if ~isfinite(pd) || abs(err) < eth || kk - kBest >= obj.NPatience
                        break
                    end
                    h = 1e-3;
                    slope = (slmeval(pd + h,loadVar("LatticeCalib.mat","KP2Pd2Keysight")) - ...
                        slmeval(pd - h,loadVar("LatticeCalib.mat","KP2Pd2Keysight"))) / (2*h);
                    uNew = u + gain * (target - pd) * slope;
                    if uNew >= obj.VoltageRange(2) && u >= obj.VoltageRange(2)
                        obj.kpWarning("KpPredistortion:pulseLevelMax","KP2 %.4g Er: not reached at VoltageRange(2) = %.4g V (%.2f%% short).", ...
                            D,obj.VoltageRange(2),-err*100);
                        break
                    end
                    u = min(max(uNew,obj.VoltageRange(1)),obj.VoltageRange(2));
                end

                if ~isfinite(pdBest)
                    obj.kpWarning("KpPredistortion:pulseNotSeen","KP2 %.4g Er: pulse not seen on the scope, nothing stored for this depth.",D);
                    s = struct('Stage',"pulse",'V0',NaN,'Alpha',NaN,'F',NaN,'Depth',D,'Error',[NaN NaN]);
                    if obj.afterTrainingPoint(s)
                        break
                    end
                    continue
                end
                % store (an exact depth is overwritten, otherwise appended)
                if isEx
                    runIdx = idxOld;
                elseif isfield(obj.Dataset,'KpPulseParameter') && iscell(obj.Dataset(2).KpPulseParameter)
                    runIdx = numel(obj.Dataset(2).KpPulseParameter) + 1;
                else
                    runIdx = 1;
                end
                obj.setDatasetCell(2,"KpPulseParameter",runIdx,D);
                obj.setDatasetCell(2,"KpPulseLevel",runIdx,uBest);
                info = obj.makeTrainInfo(best);
                info.BestIteration = kBest;
                info.NIterations = numel(errHist);
                info.MeasuredPd = pdBest;
                info.TargetPd = target;
                info.CalibrationLevel = uCal;
                info.Window = win;
                % (NEW) the settings (V0, alpha, start, pulse depth) that need this KP2 depth;
                % kept from earlier trainings of the same depth
                oldInfo = obj.getDatasetCell(2,"KpPulseTrainInfo",runIdx);
                oldReq = [];
                if isEx && isstruct(oldInfo) && isfield(oldInfo,'Requests')
                    oldReq = oldInfo.Requests;
                end
                info.Requests = obj.mergePulseRequests(oldReq,requests{dd});
                if obj.IsSaveErrorHistory
                    info.ErrorHistory = errHist;
                end
                obj.setDatasetCell(2,"KpPulseTrainInfo",runIdx,info);
                fprintf("KP2 pulse level %.4g Er: %.5g V (calibration %.5g V), error %.3g (iteration %d of %d)\n", ...
                    D,uBest,uCal,best,kBest,numel(errHist));

                s = struct('Stage',"pulse",'V0',NaN,'Alpha',NaN,'F',NaN,'Depth',D,'Error',[NaN best]);
                if obj.afterTrainingPoint(s)
                    break
                end
            end
            obj.saveObj
            obj.setHardware
            fprintf("KP2 pulse levels done (%.1f min).\n",toc(tStart)/60);
        end

        function [pd,trace,tTrace,iWin] = measurePulsePlateau(obj,chIdx,tPre,win)
            % (NEW) Mean PD level [V] of channel chIdx over win [s] after its turn-on edge
            % (50% between dark and the trace maximum) in the last scope shot.
            scopeSr = obj.Scope.SamplingRate;
            trace = double(obj.Scope.Sample(chIdx,:));
            tTrace = (0:numel(trace)-1) / scopeSr;
            v = movmean(trace,5);
            base = median(v(1:round(0.8*tPre*scopeSr)));
            iOn = find(v > base + 0.5*(max(v) - base),1,'first');
            pd = NaN; iWin = [];
            if isempty(iOn)
                return
            end
            iWin = (iOn + round(win(1)*scopeSr)) : min(numel(trace), iOn + round(win(2)*scopeSr));
            if numel(iWin) < 10
                iWin = [];
                return
            end
            pd = mean(trace(iWin));
        end

        function tf = pulseSeen(obj,chList,tPre,expAmp)
            % (NEW) true if every channel in chList rose by at least 30% of its expected
            % PD amplitude expAmp [V] (one per channel in chList) in the last scope shot
            tf = true;
            scopeSr = obj.Scope.SamplingRate;
            nBase = round(0.8 * tPre * scopeSr);
            for m = 1:numel(chList)
                v = movmean(double(obj.Scope.Sample(chList(m),:)),5);
                if numel(v) <= nBase || ~(max(v) - median(v(1:nBase)) > 0.3 * expAmp(m))
                    tf = false;
                    return
                end
            end
        end

        function ClearKpPulseDataset(obj)
            % (NEW) Remove all trained KP2 pulse levels and save
            for f = ["KpPulseParameter","KpPulseLevel","KpPulseTrainInfo"]
                if isfield(obj.Dataset,f)
                    for chIdx = 1:numel(obj.Dataset)
                        obj.Dataset(chIdx).(f) = {};
                    end
                end
            end
            obj.saveObj
        end


        function tc = crossTime(~,t,v,thr,i0,i1,mode)
            % (NEW) Time where v crosses thr between samples i0 and i1, linearly
            % interpolated. mode: "up" / "down" = first crossing that way, "lastdown" = last
            % downward crossing. NaN if there is none.
            tc = NaN;
            i0 = max(1,round(i0));
            i1 = min(numel(v),round(i1));
            if i1 - i0 < 1
                return
            end
            a = v(i0:i1) > thr;
            switch mode
                case "up"
                    k = find(~a(1:end-1) & a(2:end),1,'first');
                case "down"
                    k = find(a(1:end-1) & ~a(2:end),1,'first');
                otherwise
                    k = find(a(1:end-1) & ~a(2:end),1,'last');
            end
            if isempty(k)
                return
            end
            j = i0 + k - 1;                            % crossing between j and j+1
            tc = t(j) + (thr - v(j)) / (v(j+1) - v(j)) * (t(j+1) - t(j));
        end

        function resetScopeState(obj)
            % (NEW) Put the instruments in the state the training always starts from
            % (setHardware twice, as the GUI does before every stage and when connecting)
            % before changing the scope record. The scope driver's set.Duration can fail
            % ("Value must be integer") when it starts from the state a previous shot left.
            obj.setHardware;
            obj.setHardware;
            pause(0.5);
        end

        function setScopeWindow(obj,need)
            % (NEW) Shortest scope record >= need [s] among 100 us, 1 ms, 10 ms at
            % SamplingRateScope, i.e. 1e5 / 1e6 / 1e7 points at 1 GS/s.
            % (FIX) Decade records only: these are the settings the training already uses
            % (setScopeSine: 100 us / 1e5 points, setHardware: 1 ms / 1e6 points). The 1-2-5
            % steps gave e.g. 50 us / 5e4 points, which the scope driver rejected
            % ("Error setting property 'NSample' ... Value must be an integer").
            durList = [1e-4, 1e-3, 1e-2];
            i = find(durList >= need, 1);
            if isempty(i)
                error("KpPredistortion:scopeWindow","Scope record of %.4g ms needed; at most 10 ms is supported here.",need*1e3);
            end
            dur = durList(i);
            obj.Scope.Duration = dur;
            obj.Scope.NSample = round(obj.SamplingRateScope * dur);
            obj.Scope.set
            obj.Scope.startFromEdge
        end

        function disconnectHardware(obj)
            % (NEW) Close the connections to the scope and both AWGs and drop the handles,
            % so another program (or the experiment's own drivers) can open the instruments
            % ("multiple VISA connection instances" errors otherwise). setHardware reconnects.
            names = ["Scope","PulseAwg","MainAwg"];
            for name = names
                dev = obj.(name);
                if isempty(dev)
                    continue
                end
                try
                    if ismethod(dev,'disconnect')
                        dev.disconnect;
                    elseif ismethod(dev,'close')
                        dev.close;
                    end
                catch ME
                    st = warning('off','backtrace');
                    warning("KpPredistortion:disconnect","%s: %s",name,ME.message);
                    warning(st);
                end
                try
                    if isa(dev,'handle') && isvalid(dev)
                        delete(dev);            % releases the driver's VISA object
                    end
                catch
                end
                obj.(name) = [];
            end
            disp("Hardware disconnected (setHardware reconnects).")
        end

        function g = responseAtFrequency(~,controlV,scopeMl,t,f,nEdge)
            % (NEW) |fundamental of the measured trace| / |fundamental of the control| at f,
            % least-squares over the error window: the loop gain per unit P for this point
            % (scope in the ILC's ML units, control in AWG volts). NaN if not measurable.
            g = NaN;
            n = min([numel(controlV), numel(scopeMl), numel(t)]);
            idx = (nEdge+1):(n-nEdge);
            if numel(idx) < 10
                return
            end
            tt = t(idx); tt = tt(:);
            A = [ones(numel(tt),1), cos(2*pi*f*tt), sin(2*pi*f*tt)];
            cu = A \ reshape(double(controlV(idx)),[],1);
            cy = A \ reshape(double(scopeMl(idx)),[],1);
            au = hypot(cu(2),cu(3));
            if au < 1e-4
                return
            end
            g = hypot(cy(2),cy(3)) / au;
        end

        function s = ifGain(~,g)
            if isfinite(g)
                s = sprintf(" (measured response g = %.2f)",g);
            else
                s = " (fixed)";
            end
        end

        function stop = afterTrainingPoint(obj,s)
            % (NEW) Called after each trained grid point has been saved in memory:
            % runs ProgressFcn (GUI progress) and reports whether a stop after this
            % point was requested. Never stops training because of a callback error.
            if ~isempty(obj.ProgressFcn)
                try
                    obj.ProgressFcn(s);
                catch
                end
            end
            drawnow; % lets GUI buttons (stop requests) be processed
            stop = obj.IsStopRequested;
            if stop
                disp("Stop requested: stopping after this grid point. Completed points are saved.")
            end
        end

        function y = periodicEdgeFill(obj,y,f,sr)
            % (NEW) Replace the first/last EdgeTime of a periodic control waveform with the
            % same waveform taken whole periods further inside, so the edges carry the
            % trained steady-state waveform instead of turn-on/turn-off corrections.
            % Left unchanged if EdgeTime is 0 or the record has too few periods.
            nEdge = round(obj.EdgeTime * sr);
            if nEdge < 1 || f <= 0
                return
            end
            shift = ceil(obj.EdgeTime * f) / f * sr;   % whole periods, in samples (may be fractional)
            n = numel(y);
            if n - 2*nEdge < 2*shift
                return
            end
            yy = y(:).';
            y(1:nEdge) = obj.localSpline(yy, (0:nEdge-1) + shift);
            y(n-nEdge+1:n) = obj.localSpline(yy, (n-nEdge:n-1) - shift);
        end

        function v = localSpline(~,yy,tq)
            % Spline interpolation of yy (sample k at time k-1) at times tq, fitted only on
            % the samples around tq: same result to high accuracy, much faster on long records
            i0 = max(1, floor(min(tq)) + 1 - 8);
            i1 = min(numel(yy), ceil(max(tq)) + 1 + 8);
            idx = i0:i1;
            v = interp1(idx - 1, yy(idx), tq, 'spline');
        end

        function tf = isPlotIteration(obj,kk)
            % (NEW) Whether to update the training plots on iteration kk (PlotEvery)
            tf = obj.PlotEvery >= 1 && mod(kk - 1, round(obj.PlotEvery)) == 0;
        end

        function selectFigure(~,n)
            % (NEW) Make figure n current without raising its window (figure(n) brings it to
            % the front on every call, which is slow and covers the GUI). Creates it if needed.
            h = findall(groot,'Type','figure','Number',n);
            if isempty(h)
                figure(n);
            else
                set(groot,'CurrentFigure',h(1));
            end
        end

        function y = filterScope(obj,y,sr)
            % Zero-phase 4th-order Butterworth low-pass at ErrorFilterFreq when IsFilterError
            % is on: flat passband (no gain or phase change at the target frequencies), so it
            % only removes noise. Skipped if the cutoff is too close to Nyquist.
            if obj.IsFilterError && obj.ErrorFilterFreq < 0.45*sr
                [b,a] = butter(4, obj.ErrorFilterFreq/(sr/2), 'low');
                y = filtfilt(b,a,double(y));
            end
        end

        %% ================= (NEW) Training records and lookup warning =================
        function info = makeTrainInfo(obj,finalError)
            % Small record stored next to each trained waveform
            info = struct();
            info.Time = char(datetime('now','Format','yyyy-MM-dd HH:mm'));
            info.FinalError = finalError;
            info.TriggerDelay = [];
            try
                info.TriggerDelay = obj.MainAwg.TriggerDelay; % AWG trigger delays active during training
            catch
            end
            info.CorrFactor = obj.CorrFactor;
            info.IsUseCorrection = obj.IsUseCorrection;
            info.InitialDepth = obj.InitialDepth;
            info.IsInverted = obj.IsInverted;
            info.SamplingRateAwg = obj.SamplingRateAwg;
        end

        function setDatasetCell(obj,chIdx,field,idx,value)
            % obj.Dataset(chIdx).(field){idx} = value, creating the cell field if needed
            field = char(field);
            if ~isfield(obj.Dataset,field) || (isempty(obj.Dataset(chIdx).(field)) && ~iscell(obj.Dataset(chIdx).(field)))
                obj.Dataset(chIdx).(field) = {};
            end
            obj.Dataset(chIdx).(field){idx} = value;
        end

        function v = getDatasetCell(obj,chIdx,field,idx)
            % obj.Dataset(chIdx).(field){idx}, or [] if it does not exist
            v = [];
            field = char(field);
            if isfield(obj.Dataset,field) && iscell(obj.Dataset(chIdx).(field)) ...
                    && idx >= 1 && idx <= numel(obj.Dataset(chIdx).(field))
                v = obj.Dataset(chIdx).(field){idx};
            end
        end

        function checkKpLookup(obj,chIdx,V0,f,alpha,beta,nCycle,rampTime,isBm,isReference)
            % Warn (one line each) when predictKp had to use a trained waveform whose key
            % does not match the request. Never stops waveform generation.
            % Silence with: warning('off','KpPredistortion:inexactLookup')
            try
                Vi = obj.getInitialDepthTarget(V0);
                if nCycle > 0
                    if isReference
                        [~,~,idx] = obj.findKpRefData(chIdx,V0,alpha,true);
                        obj.warnIfInexact(chIdx,"reference","KpRefParameter","KpRefTrainInfo",...
                            ["V0","alpha"],[V0;alpha],idx)
                    else
                        [~,~,idx] = obj.findKpModData(chIdx,V0,f,alpha,beta);
                        obj.warnIfInexact(chIdx,"mod","KpParameter","KpTrainInfo",...
                            ["V0","f","alpha","beta"],[V0;f;alpha;beta],idx)
                    end
                end
                rampNames = ["V0","alpha","beta","inverted","Vi","time"];
                [~,~,idx] = obj.findKpRampData(chIdx,V0,alpha,beta,obj.IsInverted,Vi,rampTime);
                obj.warnIfInexact(chIdx,"ramp","KpRampParameter","KpRampTrainInfo",...
                    rampNames,[V0;alpha;beta;double(obj.IsInverted);Vi;rampTime],idx)
                if isBm
                    [~,~,idx] = obj.findKpRampData(chIdx,V0,alpha,beta,obj.IsInverted,Vi,obj.BmTime);
                    obj.warnIfInexact(chIdx,"BM ramp","KpRampParameter","KpRampTrainInfo",...
                        rampNames,[V0;alpha;beta;double(obj.IsInverted);Vi;obj.BmTime],idx)
                end
            catch
            end
        end

        function warnIfInexact(obj,chIdx,label,paramField,infoField,names,req,idx)
            used = obj.Dataset(chIdx).(paramField){idx};
            req = double(req(:));
            used = double(used(:));
            if numel(used) == numel(req)
                bad = abs(used - req) > 1e-4 * max(abs(req),1); % (relative; e.g. alpha typed to 6 digits still matches)
                if ~any(bad)
                    return
                end
                k = find(bad).';
                diffs = strjoin(arrayfun(@(j) sprintf('%s %.10g->%.10g',names(j),req(j),used(j)),k,'UniformOutput',false),', ');
            else
                diffs = 'stored key has a different format';
            end
            info = obj.getDatasetCell(chIdx,infoField,idx);
            if isstruct(info) && isfield(info,'Time')
                when = info.Time;
            else
                when = 'no timestamp';
            end
            st = warning('off','backtrace');
            warning('KpPredistortion:inexactLookup','KP%d %s: no exact trained match, using #%d (%s): %s',...
                chIdx,label,idx,when,diffs);
            warning(st);
        end
    end
end

