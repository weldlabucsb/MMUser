classdef KppTrainingApp < handle
    % GUI for KP waveform training: replaces editing/commenting kppTraining.m.
    % Start with:   app = KppTrainingApp;
    %
    % Tabs
    %   Train      what to train now (V0, Vi, inversion, alpha/f lists, stages)
    %   Queue      several training jobs run one after another
    %   Preview    what kpControl would send (incl. hold and static reference), and
    %              the scope check of the KP1-KP2 timing
    %   Settings   things changed less often (folder, CorrFactor, delay estimate,
    %              convergence, grid defaults)
    %   Dataset    what is trained, and maintenance (clear / tidy)
    %
    % The GUI only sets KpPredistortion properties and calls the same methods the
    % script did (setHardware, measureDelay, getKpRampData, getKpModData, ...).
    % Settings stored in the kpp object (CorrFactor etc.) are read from it when a
    % file is loaded and written back before each run; they are saved with the
    % object as before. GUI-only choices are remembered between sessions.

    properties
        Kpp                       % loaded KpPredistortion object (handle)
        DataPath = ""             % file it was loaded from
        Queue                     % training jobs (struct array, see emptyJobs)
        IsBusy = false
        StopRequested = false
        IsHardwareReady = false   % setHardware + measureDelay done since loading
        CurStage = ""             % key of the stage running now (ramp/bm/mod/ref)
        CurJob = 0                % queue row being run (0 = Run now)
        Prog = []                 % per-stage progress of the running job
    end

    properties (Access = private)
        UI = struct()             % component handles
    end

    properties (Constant, Access = private)
        PrefFile = fullfile(prefdir,'KppTrainingApp_settings.mat')
        DefaultFolder = "B:\_Li\_LithiumData\HardwareLogs\KpPredistortionData"
    end

    %% ============================== Construction ==============================
    methods
        function obj = KppTrainingApp()
            obj.Queue = KppTrainingApp.emptyJobs();
            obj.buildUI();
            obj.loadPrefs();
            obj.updateGridPreview();
            obj.updateNCycle();
            obj.setBusy(false);
            obj.log("Ready. Settings in the Settings tab are read from the loaded kpp file.");
            if obj.UI.AutoLoad.Value
                drawnow;
                obj.loadLatest();
            else
                obj.log("No file loaded yet: use Dataset > Load latest (or Load file...).");
            end
        end

        function delete(obj)
            if isfield(obj.UI,'Fig') && isvalid(obj.UI.Fig)
                delete(obj.UI.Fig);
            end
        end
    end

    %% ================================ UI layout ===============================
    methods (Access = private)
        function buildUI(obj)
            fig = uifigure('Name','KP training','Position',[80 60 1180 800]);
            fig.CloseRequestFcn = @(~,~) obj.onClose();
            obj.UI.Fig = fig;

            main = uigridlayout(fig,[3 1]);
            main.RowHeight = {'1x',28,140};
            main.Padding = [8 8 8 8];

            tg = uitabgroup(main);
            tg.Layout.Row = 1;
            obj.UI.TrainTab = uitab(tg,'Title','Train');
            obj.buildTrainTab(obj.UI.TrainTab);
            obj.buildQueueTab(uitab(tg,'Title','Queue'));
            obj.buildPreviewTab(uitab(tg,'Title','Preview & verify'));
            obj.buildSettingsTab(uitab(tg,'Title','Settings'));
            obj.buildDatasetTab(uitab(tg,'Title','Dataset'));
            obj.UI.Tabs = tg;

            % Status bar
            sb = uigridlayout(main,[1 5]);
            sb.Layout.Row = 2;
            sb.ColumnWidth = {20,'1x',175,175,130};
            sb.Padding = [0 0 0 0];
            obj.UI.Lamp = uilamp(sb,'Color',[0.2 0.75 0.3]);
            obj.UI.Status = uilabel(sb,'Text','Idle');
            obj.UI.StopPoint = uibutton(sb,'push','Text','Stop after this grid point', ...
                'ButtonPushedFcn',@(~,~) obj.onStopPoint(), ...
                'Tooltip','The grid point training now converges and is saved, then training stops (the data file is saved as usual).');
            obj.UI.Stop = uibutton(sb,'push','Text','Stop after current stage', ...
                'ButtonPushedFcn',@(~,~) obj.onStop(), ...
                'Tooltip','Finishes the whole stage running now (e.g. the full mod grid), then stops before the next stage, alpha/f pair or queue job.');
            obj.UI.ToWs = uibutton(sb,'push','Text','kpp to workspace', ...
                'ButtonPushedFcn',@(~,~) obj.onToWorkspace(), ...
                'Tooltip','assignin(''base'',''kpp'',...) - the same object the GUI uses');

            % Log
            obj.UI.Log = uitextarea(main,'Editable','off','FontName','Consolas');
            obj.UI.Log.Layout.Row = 3;
            obj.UI.Log.Value = {''};
        end

        function buildTrainTab(obj,tab)
            g = uigridlayout(tab,[1 2]);
            g.ColumnWidth = {'1x','1x'};

            % ---------- left: lattice + grid ----------
            left = uigridlayout(g,[2 1]);
            left.RowHeight = {170,'1x'};
            left.Padding = [0 0 0 0];

            p = uipanel(left,'Title','Lattice');
            pg = uigridlayout(p,[4 2]); pg.ColumnWidth = {190,'1x'};
            KppTrainingApp.lab(pg,1,'V0 [Er]');
            obj.UI.V0 = uieditfield(pg,'text','Value','10', ...
                'Tooltip','One value, or several separated by spaces (e.g. "8 10"); each is trained in turn.', ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.V0.Layout.Row = 1; obj.UI.V0.Layout.Column = 2;
            KppTrainingApp.lab(pg,2,'Initial depth Vi [Er]');
            obj.UI.Vi = uieditfield(pg,'numeric','Value',20,'Limits',[0 Inf], ...
                'Tooltip','kpp.InitialDepth: |V_eff| at the end of the ramp. Also sets the modulation start phase.', ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.Vi.Layout.Row = 2; obj.UI.Vi.Layout.Column = 2;
            KppTrainingApp.lab(pg,3,'Initial condition');
            obj.UI.Inversion = uidropdown(pg,'Items',{'Inverted','Non-inverted','Both'},'Value','Inverted', ...
                'Tooltip',['Both: ramps are trained for each case. Modulation and reference waveforms do not ' ...
                'depend on the inversion, so they are trained once.'], ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.Inversion.Layout.Row = 3; obj.UI.Inversion.Layout.Column = 2;
            KppTrainingApp.lab(pg,4,'Ramp time [ms]');
            obj.UI.RampTime = uieditfield(pg,'numeric','Value',10,'Limits',[0.001 Inf]);
            obj.UI.RampTime.Layout.Row = 4; obj.UI.RampTime.Layout.Column = 2;

            p = uipanel(left,'Title','Training grid');
            pg = uigridlayout(p,[6 2]); pg.ColumnWidth = {190,'1x'};
            pg.RowHeight = {22,22,22,22,'fit','fit'};
            KppTrainingApp.lab(pg,1,'Grid source');
            obj.UI.GridSource = uidropdown(pg,'Items',{'Custom lists','Phase-diagram default'},'Value','Custom lists', ...
                'Tooltip',['Custom lists = kpp.IsOverride true with the lists below. Default = NGrid x NGrid over ' ...
                'alpha from the Vi limit to AlphaMaximum and FrequencyRange (Settings tab).'], ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.GridSource.Layout.Row = 1; obj.UI.GridSource.Layout.Column = 2;
            KppTrainingApp.lab(pg,2,'hw alpha list');
            obj.UI.AlphaExpr = uieditfield(pg,'text','Value','linspace(8,60,10)', ...
                'Tooltip','Any MATLAB expression: 60, [8 30 60], linspace(8,60,10) ... (hardware alpha, i.e. alpha*beta in the Hamiltonian)', ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.AlphaExpr.Layout.Row = 2; obj.UI.AlphaExpr.Layout.Column = 2;
            KppTrainingApp.lab(pg,3,'f list [MHz]');
            obj.UI.FreqExpr = uieditfield(pg,'text','Value','linspace(0.1,2.4,10)', ...
                'Tooltip','Any MATLAB expression in MHz: 2.4, [0.55 1.4 2.4], linspace(0.1,2.4,10) ...', ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.FreqExpr.Layout.Row = 3; obj.UI.FreqExpr.Layout.Column = 2;
            KppTrainingApp.lab(pg,4,'Combine');
            obj.UI.Pairing = uidropdown(pg,'Items',{'Grid (every alpha with every f)','Paired (alpha(i) with f(i))'}, ...
                'Value','Grid (every alpha with every f)', ...
                'Tooltip','Paired: e.g. constant alpha/Omega cuts or a list of specific points. Lists must be the same length.', ...
                'ValueChangedFcn',@(~,~) obj.updateGridPreview());
            obj.UI.Pairing.Layout.Row = 4; obj.UI.Pairing.Layout.Column = 2;
            obj.UI.GridInfo = uilabel(pg,'Text','','WordWrap','on');
            obj.UI.GridInfo.Layout.Row = 5; obj.UI.GridInfo.Layout.Column = [1 2];
            obj.UI.GridWarn = uilabel(pg,'Text','','WordWrap','on','FontColor',[0.75 0.35 0]);
            obj.UI.GridWarn.Layout.Row = 6; obj.UI.GridWarn.Layout.Column = [1 2];

            % ---------- right: stages + run ----------
            right = uigridlayout(g,[2 1]);
            right.RowHeight = {250,'1x'};
            right.Padding = [0 0 0 0];

            p = uipanel(right,'Title','Stages (run in this order)');
            pg = uigridlayout(p,[7 2]); pg.ColumnWidth = {190,'1x'};
            obj.UI.DoRamp = uicheckbox(pg,'Text','1. Ramp up to Vi','Value',false, ...
                'Tooltip','getKpRampData(V0) for each alpha (and each inversion if Both).');
            obj.UI.DoRamp.Layout.Row = 1; obj.UI.DoRamp.Layout.Column = [1 2];
            obj.UI.DoBm = uicheckbox(pg,'Text','2. Bandmapping ramp-down','Value',false, ...
                'Tooltip','getKpRampData(V0, low-pass) with RampTime = BM time; RampTime is restored afterwards.');
            obj.UI.DoBm.Layout.Row = 2; obj.UI.DoBm.Layout.Column = [1 2];
            KppTrainingApp.lab(pg,3,'    BM time [us] / low-pass [Hz]');
            bmg = uigridlayout(pg,[1 2]); bmg.Padding = [0 0 0 0];
            bmg.Layout.Row = 3; bmg.Layout.Column = 2;
            obj.UI.BmTime = uieditfield(bmg,'numeric','Value',400,'Limits',[1 Inf]);
            obj.UI.BmLowPass = uieditfield(bmg,'numeric','Value',1e5,'Limits',[1 Inf]);
            obj.UI.DoMod = uicheckbox(pg,'Text','3. Modulation','Value',true,'Tooltip','getKpModData(V0)');
            obj.UI.DoMod.Layout.Row = 4; obj.UI.DoMod.Layout.Column = [1 2];
            obj.UI.DoRef = uicheckbox(pg,'Text','4. Static reference (no modulation)','Value',false, ...
                'Tooltip','getKpRefData(V0): each beam held at its DC depth for every alpha (needs the newer KpPredistortion).');
            obj.UI.DoRef.Layout.Row = 5; obj.UI.DoRef.Layout.Column = [1 2];
            obj.UI.DoPulse = uicheckbox(pg,'Text','5. KP2 pulse levels, depths [Er]','Value',false, ...
                'Tooltip',['getKpPulseData(V0, depths): trains KP2''s DC level for KP1''s end-of-mod (and reference) depth ' ...
                '+ each effective pulse depth, for every alpha and inversion of this job. Used when "Use trained KP2 pulse ' ...
                'levels" is ticked in Settings.']);
            obj.UI.DoPulse.Layout.Row = 6; obj.UI.DoPulse.Layout.Column = 1;
            obj.UI.PulseDepths = uieditfield(pg,'text','Value','100', ...
                'Tooltip','Effective pulse depths V_KP2 - V_KP1 [Er]: one value or a MATLAB expression, e.g. 100 or [50 100 200].');
            obj.UI.PulseDepths.Layout.Row = 6; obj.UI.PulseDepths.Layout.Column = 2;
            obj.UI.GuessOld = uicheckbox(pg,'Text','Start from stored waveforms (IsGuessUsingOldData)','Value',true, ...
                'Tooltip','Retraining starts from the stored waveform (few iterations). Untick after recalibrating or if stored waveforms are suspect.');
            obj.UI.GuessOld.Layout.Row = 7; obj.UI.GuessOld.Layout.Column = [1 2];

            p = uipanel(right,'Title','Run');
            pg = uigridlayout(p,[6 1]);
            pg.RowHeight = {32,32,32,32,'fit','1x'};
            obj.UI.Connect = uibutton(pg,'push','Text','Connect hardware + measure delay', ...
                'ButtonPushedFcn',@(~,~) obj.onConnect(), ...
                'Tooltip','setHardware twice, pause, set DelayTimeEstimated, measureDelay (as in kppTraining). Run does this automatically if needed.');
            obj.UI.Disconnect = uibutton(pg,'push','Text','Disconnect hardware', ...
                'ButtonPushedFcn',@(~,~) obj.onDisconnect(), ...
                'Tooltip',['Closes the scope and AWG connections, so the experiment can open the instruments ' ...
                '(avoids "multiple VISA connection" errors). Also done when the GUI closes. Connect or Run reconnects.']);
            obj.UI.RunNow = uibutton(pg,'push','Text','Run now','FontWeight','bold', ...
                'ButtonPushedFcn',@(~,~) obj.onRunNow());
            obj.UI.AddQueue = uibutton(pg,'push','Text','Add to queue', ...
                'ButtonPushedFcn',@(~,~) obj.onAddToQueue());
            obj.UI.HwInfo = uilabel(pg,'Text','Hardware: not connected this session','WordWrap','on');
        end

        function buildQueueTab(obj,tab)
            g = uigridlayout(tab,[2 1]);
            g.RowHeight = {'1x',32};
            obj.UI.QueueTable = uitable(g,'ColumnName', ...
                {'#','Status','Progress (points done / total per stage)','V0','Vi','Initial','Ramp [ms]','alpha','f [MHz]','Combine','Stages','Old guess'}, ...
                'ColumnWidth',{30,65,250,45,40,85,65,130,130,65,'auto',65}, ...
                'RowName',{},'Data',cell(0,12));
            bg = uigridlayout(g,[1 7]); bg.Padding = [0 0 0 0];
            bg.ColumnWidth = {130,130,150,110,110,110,'1x'};
            obj.UI.RunQueue = uibutton(bg,'push','Text','Run queue','FontWeight','bold', ...
                'ButtonPushedFcn',@(~,~) obj.onRunQueue());
            obj.UI.QRemove = uibutton(bg,'push','Text','Remove selected', ...
                'ButtonPushedFcn',@(~,~) obj.onQueueRemove());
            obj.UI.QToForm = uibutton(bg,'push','Text','Load selected into Train', ...
                'ButtonPushedFcn',@(~,~) obj.onQueueToForm());
            obj.UI.QClear = uibutton(bg,'push','Text','Clear queue', ...
                'ButtonPushedFcn',@(~,~) obj.onQueueClear());
            obj.UI.QSave = uibutton(bg,'push','Text','Save queue...', ...
                'ButtonPushedFcn',@(~,~) obj.onQueueSave());
            obj.UI.QLoad = uibutton(bg,'push','Text','Load queue...', ...
                'ButtonPushedFcn',@(~,~) obj.onQueueLoad());
            uilabel(bg,'Text','Jobs run top to bottom with the Settings tab as it is when the queue starts.','WordWrap','on');
        end

        function buildPreviewTab(obj,tab)
            g = uigridlayout(tab,[1 2]);
            g.ColumnWidth = {360,'1x'};

            p = uipanel(g,'Title','kpControl inputs');
            pg = uigridlayout(p,[19 2]); pg.ColumnWidth = {170,'1x'};
            pg.RowHeight = [repmat({22},1,16),{'fit',32,32}];
            pg.RowSpacing = 5;
            try, pg.Scrollable = 'on'; catch, end
            r = 0;
            r=r+1; KppTrainingApp.lab(pg,r,'V0 [Er]');
            obj.UI.PV0 = KppTrainingApp.num(pg,r,10);
            r=r+1; KppTrainingApp.lab(pg,r,'f [MHz]');
            obj.UI.Pf = KppTrainingApp.num(pg,r,2.4); obj.UI.Pf.ValueChangedFcn = @(~,~) obj.updateNCycle();
            r=r+1; KppTrainingApp.lab(pg,r,'hw alpha');
            obj.UI.PAlpha = KppTrainingApp.num(pg,r,60);
            r=r+1; KppTrainingApp.lab(pg,r,'beta');
            obj.UI.PBeta = KppTrainingApp.num(pg,r,0.5);
            r=r+1; KppTrainingApp.lab(pg,r,'Mod time [ms]');
            obj.UI.PModTime = KppTrainingApp.num(pg,r,1); obj.UI.PModTime.ValueChangedFcn = @(~,~) obj.updateNCycle();
            r=r+1; KppTrainingApp.lab(pg,r,'Ramp time [ms]');
            obj.UI.PRamp = KppTrainingApp.num(pg,r,10);
            r=r+1; obj.UI.PInv = uicheckbox(pg,'Text','Inverted','Value',true);
            obj.UI.PInv.Layout.Row = r; obj.UI.PInv.Layout.Column = [1 2];
            r=r+1; KppTrainingApp.lab(pg,r,'Vi [Er]');
            obj.UI.PVi = KppTrainingApp.num(pg,r,20);
            r=r+1; KppTrainingApp.lab(pg,r,'Hold before mod [ms]');
            obj.UI.PHold = KppTrainingApp.num(pg,r,0);
            obj.UI.PHold.Tooltip = 'Constant at the ramp end value (not trained). 0 = no hold.';
            r=r+1; obj.UI.PRef = uicheckbox(pg,'Text','Static reference instead of modulation','Value',false);
            obj.UI.PRef.Layout.Row = r; obj.UI.PRef.Layout.Column = [1 2];
            r=r+1; obj.UI.PBm = uicheckbox(pg,'Text','Bandmapping ramp-down','Value',false);
            obj.UI.PBm.Layout.Row = r; obj.UI.PBm.Layout.Column = [1 2];
            r=r+1; KppTrainingApp.lab(pg,r,'BM time [us]');
            obj.UI.PBmTime = KppTrainingApp.num(pg,r,400);
            r=r+1; obj.UI.PPulse = uicheckbox(pg,'Text','Lattice pulse after the mod, then lattices off','Value',false, ...
                'Tooltip',['kpControl isPulseLattice: KP1 holds its trained end-of-mod level, KP2 goes to KP1 + pulse depth, ' ...
                'then both beams off for PulseOffTime (Settings). The mod is not changed. Not with bandmapping.']);
            obj.UI.PPulse.Layout.Row = r; obj.UI.PPulse.Layout.Column = [1 2];
            r=r+1; KppTrainingApp.lab(pg,r,'Pulse time [us]');
            obj.UI.PPulseTime = KppTrainingApp.num(pg,r,1);
            obj.UI.PPulseTime.Tooltip = 'Played in whole AWG samples (5 ns at 200 MS/s).';
            r=r+1; KppTrainingApp.lab(pg,r,'Pulse depth [Er] (V_KP2 - V_KP1)');
            obj.UI.PPulseDepth = KppTrainingApp.num(pg,r,100);
            obj.UI.PPulseDepth.Tooltip = ['Effective lattice during the pulse, same sign convention as V0. Only KP2 changes: ' ...
                'KP2 = KP1 + depth. E.g. mod ends at KP1 300 / KP2 310 Er, depth 100 -> KP2 400, KP1 stays 300. ' ...
                'Negative = KP1 dominant (KP2 below KP1).'];
            r=r+1; KppTrainingApp.lab(pg,r,'Zoom width [us] / on');
            zg = uigridlayout(pg,[1 2]); zg.Padding = [0 0 0 0]; zg.ColumnSpacing = 4;
            zg.Layout.Row = r; zg.Layout.Column = 2;
            obj.UI.PZoom = uieditfield(zg,'numeric','Value',10,'ValueDisplayFormat','%.10g');
            obj.UI.PZoom.Tooltip = 'Second plot shows this much of the chosen junction at full resolution.';
            obj.UI.PZoomAt = uidropdown(zg,'Items',{'Mod start','Pulse'},'Value','Mod start', ...
                'Tooltip','Mod start: ramp/hold -> mod junction. Pulse: mod -> pulse -> off.');
            r=r+1; obj.UI.PNCycle = uilabel(pg,'Text','','WordWrap','on');
            obj.UI.PNCycle.Layout.Row = r; obj.UI.PNCycle.Layout.Column = [1 2];
            r=r+1;
            obj.UI.Preview = uibutton(pg,'push','Text','Preview waveform','FontWeight','bold', ...
                'ButtonPushedFcn',@(~,~) obj.onPreview(), ...
                'Tooltip','Builds both channels exactly as kpControl does, from the loaded object. No hardware.');
            obj.UI.Preview.Layout.Row = r; obj.UI.Preview.Layout.Column = 1;
            obj.UI.CopyCall = uibutton(pg,'push','Text','Copy kpControl call', ...
                'ButtonPushedFcn',@(~,~) obj.onCopyCall());
            obj.UI.CopyCall.Layout.Row = r; obj.UI.CopyCall.Layout.Column = 2;
            r=r+1;
            obj.UI.CheckTiming = uibutton(pg,'push','Text','Check mod timing (scope)', ...
                'ButtonPushedFcn',@(~,~) obj.onCheckTiming(), ...
                'Tooltip','checkKpTiming(V0,f,alpha,beta): plays the mod segments as kpControl builds them and measures the timing between the beams. Needs hardware.');
            obj.UI.CheckTiming.Layout.Row = r; obj.UI.CheckTiming.Layout.Column = 1;
            obj.UI.CheckPulse = uibutton(pg,'push','Text','Check pulse (scope)', ...
                'ButtonPushedFcn',@(~,~) obj.onCheckPulse(), ...
                'Tooltip',['checkKpPulse(V0, alpha, beta, ramp time, pulse time, pulse depth): plays the pulse after a 10 us hold at ' ...
                'the trained end-of-mod levels, with the levels kpControl uses, and measures each level in Er, the effective depth, ' ...
                'pulse width and the KP1-KP2 turn-off timing left after PulseSkew. Offers to apply it. Needs hardware.']);
            obj.UI.CheckPulse.Layout.Row = r; obj.UI.CheckPulse.Layout.Column = 2;

            rg = uigridlayout(g,[3 1]);
            rg.RowHeight = {'1x','1x',110};
            obj.UI.AxFull = uiaxes(rg);
            title(obj.UI.AxFull,'Whole waveform (envelope)'); xlabel(obj.UI.AxFull,'t [ms]'); ylabel(obj.UI.AxFull,'AWG [V]');
            obj.UI.AxZoom = uiaxes(rg);
            title(obj.UI.AxZoom,'Junction (zoom)'); xlabel(obj.UI.AxZoom,'t [us]'); ylabel(obj.UI.AxZoom,'AWG [V]');
            obj.UI.PInfo = uitextarea(rg,'Editable','off','FontName','Consolas');
        end

        function buildSettingsTab(obj,tab)
            g = uigridlayout(tab,[1 2]);
            g.ColumnWidth = {'1x','1x'};

            % ---------- left ----------
            p = uipanel(g,'Title','Files, calibration, delay, hardware');
            pg = uigridlayout(p,[15 3]); pg.ColumnWidth = {200,'1x',80};
            pg.RowHeight = repmat({22},1,15);
            KppTrainingApp.lab(pg,1,'Data folder (load)');
            obj.UI.Folder = uieditfield(pg,'text','Value',char(obj.DefaultFolder), ...
                'Tooltip','Where "Load latest" looks. Training saves where KpPredistortion.saveObj says (same folder unless you changed it).');
            obj.UI.Folder.Layout.Row = 1; obj.UI.Folder.Layout.Column = 2;
            b = uibutton(pg,'push','Text','Browse...','ButtonPushedFcn',@(~,~) obj.onBrowseFolder());
            b.Layout.Row = 1; b.Layout.Column = 3;
            obj.UI.AutoLoad = uicheckbox(pg,'Text','Load latest file when the GUI opens','Value',true);
            obj.UI.AutoLoad.Layout.Row = 2; obj.UI.AutoLoad.Layout.Column = [1 3];

            obj.UI.UseCorr = uicheckbox(pg,'Text','Use AM-spectroscopy correction (IsUseCorrection)','Value',true);
            obj.UI.UseCorr.Layout.Row = 4; obj.UI.UseCorr.Layout.Column = [1 3];
            KppTrainingApp.lab(pg,5,'CorrFactor  KP1 / KP2');
            [obj.UI.Corr1,obj.UI.Corr2] = KppTrainingApp.pair(pg,5,0.954633,0.984628);

            KppTrainingApp.lab(pg,7,'Delay estimate KP1 / KP2 [us]');
            [obj.UI.Delay1,obj.UI.Delay2] = KppTrainingApp.pair(pg,7,2.8,2.9);
            obj.UI.Delay1.Tooltip = 'DelayTimeEstimated: starting guess for measureDelay';
            obj.UI.MeasureDelay = uicheckbox(pg,'Text','Measure delay when connecting (measureDelay)','Value',true);
            obj.UI.MeasureDelay.Layout.Row = 8; obj.UI.MeasureDelay.Layout.Column = [1 3];
            obj.UI.AlignTiming = uicheckbox(pg,'Text','Correct KP1-KP2 timing in predictKpMod (IsAlignBeamTiming)','Value',true);
            obj.UI.AlignTiming.Layout.Row = 9; obj.UI.AlignTiming.Layout.Column = [1 3];

            obj.UI.ResetHw = uicheckbox(pg,'Text','setHardware x2 before each stage (as in kppTraining)','Value',true);
            obj.UI.ResetHw.Layout.Row = 11; obj.UI.ResetHw.Layout.Column = [1 3];
            obj.UI.GenDb = uicheckbox(pg,'Text','Use generic database (IsUseGenDatabase)','Value',false);
            obj.UI.GenDb.Layout.Row = 12; obj.UI.GenDb.Layout.Column = [1 3];
            obj.UI.SaveHist = uicheckbox(pg,'Text','Save per-iteration error history (gain analysis)','Value',false, ...
                'Tooltip',['IsSaveErrorHistory: stores every iteration''s error with each mod waveform so the convergence ' ...
                'rate per frequency can be analysed. Off = only the best error (normal operation).']);
            obj.UI.SaveHist.Layout.Row = 13; obj.UI.SaveHist.Layout.Column = [1 3];
            KppTrainingApp.lab(pg,14,'Pulse: lattices-off time [us]');
            obj.UI.PulseOff = KppTrainingApp.num(pg,14,100);
            obj.UI.PulseOff.Tooltip = 'PulseOffTime: both beams at -1 V (VoltageRange(1)) for this long after a lattice pulse, ending the waveform.';
            KppTrainingApp.lab(pg,15,'Pulse: KP1-KP2 skew [ns]');
            obj.UI.PulseSkew = uieditfield(pg,'text','Value','auto');
            obj.UI.PulseSkew.Layout.Row = 15; obj.UI.PulseSkew.Layout.Column = 2;
            obj.UI.PulseSkew.Tooltip = ['PulseSkew: KP1 - KP2 delay of the light, used to switch both beams off together after the pulse ' ...
                '(positive = KP1 later, so KP1 is switched off earlier; the mod is never changed). ' ...
                '"auto" = from measureDelay (as the mod training); 0 = no correction; or the value "Check pulse" measures.'];

            % ---------- right ----------
            p = uipanel(g,'Title','Convergence, grid defaults, advanced');
            pg = uigridlayout(p,[17 3]); pg.ColumnWidth = {200,'1x',80};
            pg.RowHeight = [repmat({22},1,15),{32,'1x'}];
            obj.UI.AdaptGain = uicheckbox(pg,'Text','Adaptive gain (from each point''s first shot)','Value',true, ...
                'Tooltip',['IsAdaptiveGain: mod training sets P = target / measured response after the first shot. ' ...
                'Off = fixed P = 0.3 as before.']);
            obj.UI.AdaptGain.Layout.Row = 12; obj.UI.AdaptGain.Layout.Column = [1 2];
            obj.UI.GainTarget = uieditfield(pg,'numeric','Value',0.8,'ValueDisplayFormat','%.10g', ...
                'Tooltip','AdaptiveGainTarget: fraction of the error removed per iteration (P*g).');
            obj.UI.GainTarget.Layout.Row = 12; obj.UI.GainTarget.Layout.Column = 3;
            KppTrainingApp.lab(pg,8,'Plot training every N iterations');
            obj.UI.PlotEvery = KppTrainingApp.num(pg,8,1);
            obj.UI.PlotEvery.Tooltip = 'PlotEvery: 1 = every iteration (as before), 5 = every 5th, 0 = no training plots (fastest).';
            KppTrainingApp.lab(pg,1,'Error threshold - ramp & BM');
            obj.UI.EthRamp = KppTrainingApp.num(pg,1,0.01);
            KppTrainingApp.lab(pg,2,'Error threshold - modulation');
            obj.UI.Eth = KppTrainingApp.num(pg,2,0.004);
            KppTrainingApp.lab(pg,3,'Error threshold - reference');
            obj.UI.EthRef = KppTrainingApp.num(pg,3,0.004);
            for c = [obj.UI.EthRamp obj.UI.Eth obj.UI.EthRef]
                c.Tooltip = 'kpp.ErrorThreshold is set to this value at the start of that stage (GUI setting, remembered between sessions).';
            end
            KppTrainingApp.lab(pg,4,'Patience [iterations]');
            obj.UI.Patience = KppTrainingApp.num(pg,4,8);
            obj.UI.Patience.Tooltip = 'NPatience: stop a channel after this many iterations without a new best error';
            obj.UI.FilterErr = uicheckbox(pg,'Text','Low-pass scope before error/update (IsFilterError)','Value',true);
            obj.UI.FilterErr.Layout.Row = 5; obj.UI.FilterErr.Layout.Column = [1 3];
            KppTrainingApp.lab(pg,6,'Filter cutoff [MHz]');
            obj.UI.FilterFreq = KppTrainingApp.num(pg,6,15);
            KppTrainingApp.lab(pg,7,'Edge time [us]');
            obj.UI.EdgeTime = KppTrainingApp.num(pg,7,2);
            obj.UI.EdgeTime.Tooltip = ['EdgeTime: each end of the mod/reference record is left out of the error and (mod) ' ...
                'refilled with the periodic waveform, so turn-on/off spikes do not drive the training. 0 = previous behaviour.'];

            KppTrainingApp.lab(pg,9,'AlphaMaximum (default grid)');
            obj.UI.AlphaMax = KppTrainingApp.num(pg,9,60);
            KppTrainingApp.lab(pg,10,'NGrid (default grid)');
            obj.UI.NGrid = KppTrainingApp.num(pg,10,10);
            KppTrainingApp.lab(pg,11,'FrequencyRange [MHz]');
            [obj.UI.FMin,obj.UI.FMax] = KppTrainingApp.pair(pg,11,0.1,2.4);

            KppTrainingApp.lab(pg,13,'Beta');
            obj.UI.Beta = KppTrainingApp.num(pg,13,0.5);
            obj.UI.Beta.Tooltip = 'Part of every training key: changing it means new waveforms are trained and looked up separately.';
            KppTrainingApp.lab(pg,14,'Training window SineDuration [us]');
            obj.UI.SineDur = KppTrainingApp.num(pg,14,80);
            obj.UI.TrainedPulse = uicheckbox(pg,'Text','Use trained KP2 pulse levels (IsTrainedPulseLevel)','Value',false, ...
                'Tooltip',['On: KP2''s pulse level comes from Train stage 5 (interpolated between trained depths; error if ' ...
                'outside them). Off: from the static calibration. KP1 always holds its trained end-of-mod level.']);
            obj.UI.TrainedPulse.Layout.Row = 15; obj.UI.TrainedPulse.Layout.Column = [1 3];

            bg = uigridlayout(pg,[1 2]); bg.Padding = [0 0 0 0];
            bg.Layout.Row = 16; bg.Layout.Column = [1 3];
            uibutton(bg,'push','Text','Read from loaded kpp','ButtonPushedFcn',@(~,~) obj.readSettingsFromKpp());
            uibutton(bg,'push','Text','Apply to loaded kpp','ButtonPushedFcn',@(~,~) obj.onApplySettings(), ...
                'Tooltip','Also done automatically at the start of every run.');
            note = uilabel(pg,'WordWrap','on','VerticalAlignment','top','Text', ...
                ['Most of these are kpp properties: read from the file, applied as soon as you change them ' ...
                '(and before each run), and saved with the object when training finishes. Every change is ' ...
                'written to the log with its full value. The three thresholds, folder, auto-load and the ' ...
                'hardware options are GUI settings.']);
            note.Layout.Row = 17; note.Layout.Column = [1 3];
            obj.wireSettingsLog();
        end

        function wireSettingsLog(obj)
            % Every change in the Settings tab is logged with its full value (and kpp
            % settings are applied right away), so it is clear the edit was taken.
            u = obj.UI;
            items = { ...
                u.Folder,'Data folder','gui'; u.AutoLoad,'Load latest on open','gui'; ...
                u.UseCorr,'IsUseCorrection','kpp'; u.Corr1,'KP1 CorrFactor','kpp'; u.Corr2,'KP2 CorrFactor','kpp'; ...
                u.Delay1,'KP1 delay estimate [us]','kpp'; u.Delay2,'KP2 delay estimate [us]','kpp'; ...
                u.MeasureDelay,'Measure delay when connecting','gui'; u.AlignTiming,'IsAlignBeamTiming','kpp'; ...
                u.ResetHw,'setHardware x2 before each stage','gui'; u.GenDb,'IsUseGenDatabase','kpp'; ...
                u.SaveHist,'IsSaveErrorHistory','kpp'; u.PlotEvery,'PlotEvery','kpp'; ...
                u.AdaptGain,'IsAdaptiveGain','kpp'; u.GainTarget,'AdaptiveGainTarget','kpp'; ...
                u.EthRamp,'Error threshold (ramp & BM)','stage'; u.Eth,'Error threshold (modulation)','stage'; ...
                u.EthRef,'Error threshold (reference)','stage'; u.Patience,'NPatience','kpp'; ...
                u.FilterErr,'IsFilterError','kpp'; u.FilterFreq,'Filter cutoff [MHz]','kpp'; ...
                u.EdgeTime,'EdgeTime [us]','kpp'; u.AlphaMax,'AlphaMaximum','kpp'; u.NGrid,'NGrid','kpp'; ...
                u.FMin,'FrequencyRange min [MHz]','kpp'; u.FMax,'FrequencyRange max [MHz]','kpp'; ...
                u.Beta,'Beta','kpp'; u.SineDur,'SineDuration [us]','kpp'; ...
                u.PulseOff,'PulseOffTime [us]','kpp'; u.PulseSkew,'PulseSkew [ns]','kpp'; ...
                u.TrainedPulse,'IsTrainedPulseLevel','kpp'};
            for ii = 1:size(items,1)
                label = items{ii,2};
                kind = items{ii,3};
                c = items{ii,1};
                c.ValueChangedFcn = @(src,evt) obj.onSettingChanged(src,evt,label,kind);
            end
        end

        function buildDatasetTab(obj,tab)
            g = uigridlayout(tab,[3 1]);
            g.RowHeight = {60,'1x',32};
            obj.UI.DsInfo = uilabel(g,'Text','No file loaded','WordWrap','on','VerticalAlignment','top');
            tg = uigridlayout(g,[1 3]); tg.Padding = [0 0 0 0];
            tg.ColumnWidth = {'1x','1x','1.2x'};
            tip = ['entry #: index of the stored waveform kpControl uses for this point (the newest copy). ' ...
                'Errors: best normalised RMS error from training, n/a for entries trained before records were kept.'];
            obj.UI.ModTable = uitable(tg,'ColumnName',{'V0','f [MHz]','alpha','beta','copies','entry #','KP1 error','KP2 error','trained'}, ...
                'RowName',{},'Data',cell(0,9),'Tooltip',tip);
            obj.UI.RampTable = uitable(tg,'ColumnName',{'V0','alpha','beta','inverted','Vi','ramp [ms]','copies','entry #','KP1 error','KP2 error','trained'}, ...
                'RowName',{},'Data',cell(0,11),'Tooltip',tip);
            obj.UI.PulseTable = uitable(tg,'ColumnName',{'KP2 depth [Er]','level [V]','calib. [V]','used for','entry #','error','trained'}, ...
                'RowName',{},'Data',cell(0,7),'Tooltip', ...
                ['Trained KP2 pulse levels (Train stage 5), newest entry per depth. calib. = static calibration level; ' ...
                'used for = the V0, alpha, start (Vi inverted / non-inverted, or after the reference) and pulse depth that ' ...
                'need this KP2 depth; error = best relative PD error. Used when "Use trained KP2 pulse levels" is ticked.']);

            bg = uigridlayout(g,[1 9]); bg.Padding = [0 0 0 0];
            bg.ColumnWidth = {110,110,'1x',120,120,135,125,125,140};
            obj.UI.LoadLatest = uibutton(bg,'push','Text','Load latest','ButtonPushedFcn',@(~,~) obj.loadLatest());
            obj.UI.LoadFile = uibutton(bg,'push','Text','Load file...','ButtonPushedFcn',@(~,~) obj.onLoadFile());
            uilabel(bg,'Text','KP1 entries shown (KP2 is trained alongside).');
            obj.UI.ClrMod = uibutton(bg,'push','Text','Clear mod data','ButtonPushedFcn',@(~,~) obj.onClear("mod"));
            obj.UI.ClrRamp = uibutton(bg,'push','Text','Clear ramp data','ButtonPushedFcn',@(~,~) obj.onClear("ramp"));
            obj.UI.ClrRef = uibutton(bg,'push','Text','Clear reference data','ButtonPushedFcn',@(~,~) obj.onClear("ref"));
            obj.UI.ClrPulse = uibutton(bg,'push','Text','Clear pulse levels','ButtonPushedFcn',@(~,~) obj.onClear("pulse"));
            obj.UI.Dedupe = uibutton(bg,'push','Text','Remove duplicates','ButtonPushedFcn',@(~,~) obj.onDedupe(), ...
                'Tooltip','removeDuplicateEntries: keep the newest copy of each key (needs a class version that has it).');
            obj.UI.UpdRamp = uibutton(bg,'push','Text','UpdateKpRampDataset','ButtonPushedFcn',@(~,~) obj.onUpdateRampDataset(), ...
                'Tooltip','Modifies ramp dataset parameters to match new ramp settings. Only run once when adjusting them.');
        end
    end

    %% ============================== Callbacks ===============================
    methods (Access = private)
        function onConnect(obj)
            if ~obj.requireKpp(), return, end
            obj.setBusy(true,"Connecting hardware...");
            try
                obj.applySettingsToKpp();
                obj.connectHardware();
            catch ME
                obj.fail(ME);
            end
            obj.setBusy(false);
        end

        function onRunNow(obj)
            if ~obj.requireKpp(), return, end
            [job,msg] = obj.jobFromForm();
            if isempty(job)
                uialert(obj.UI.Fig,msg,'Check the Train tab');
                return
            end
            obj.runJobs(job,false);
        end

        function onAddToQueue(obj)
            [job,msg] = obj.jobFromForm();
            if isempty(job)
                uialert(obj.UI.Fig,msg,'Check the Train tab');
                return
            end
            job.Status = "queued";
            obj.Queue(end+1) = job;
            obj.refreshQueue();
            obj.log("Added to queue: " + obj.jobSummary(job));
        end

        function onRunQueue(obj)
            if ~obj.requireKpp(), return, end
            idx = find([obj.Queue.Status] ~= "done");
            if isempty(idx)
                uialert(obj.UI.Fig,'Nothing left to run in the queue.','Queue');
                return
            end
            obj.runJobs(idx,true);
        end

        function onQueueRemove(obj)
            r = obj.selectedQueueRows();
            if isempty(r), return, end
            obj.Queue(r) = [];
            obj.refreshQueue();
        end

        function onQueueToForm(obj)
            r = obj.selectedQueueRows();
            if isempty(r), return, end
            obj.setFormFromJob(obj.Queue(r(1)));
            obj.UI.Tabs.SelectedTab = obj.UI.TrainTab;
        end

        function onQueueClear(obj)
            if isempty(obj.Queue), return, end
            if strcmp(uiconfirm(obj.UI.Fig,'Remove all jobs from the queue?','Clear queue', ...
                    'Options',{'Clear','Cancel'},'DefaultOption',2),'Clear')
                obj.Queue = KppTrainingApp.emptyJobs();
                obj.refreshQueue();
            end
        end

        function onQueueSave(obj)
            [f,p] = uiputfile('*.mat','Save queue','kppQueue.mat');
            if isequal(f,0), return, end
            queue = obj.Queue; %#ok<NASGU>
            save(fullfile(p,f),'queue');
            obj.log("Queue saved to " + string(fullfile(p,f)));
        end

        function onQueueLoad(obj)
            [f,p] = uigetfile('*.mat','Load queue');
            if isequal(f,0), return, end
            s = load(fullfile(p,f),'queue');
            q = KppTrainingApp.normalizeJobs(s.queue);
            for ii = 1:numel(q)
                q(ii).Status = "queued";
                q(ii).Progress = "";
            end
            obj.Queue = q;
            obj.refreshQueue();
            obj.log("Queue loaded (" + numel(q) + " jobs).");
        end

        function onStop(obj)
            if obj.IsBusy
                obj.StopRequested = true;
                obj.UI.Status.Text = "Stopping after the current stage...";
                obj.log("Stop requested: the stage running now finishes, then training stops.");
            end
        end

        function onStopPoint(obj)
            if ~obj.IsBusy, return, end
            obj.StopRequested = true;      % also stop the remaining stages / queue jobs
            if ~isempty(obj.Kpp) && isprop(obj.Kpp,'IsStopRequested')
                obj.Kpp.IsStopRequested = true;
                obj.UI.Status.Text = "Stopping after the current grid point...";
                obj.log("Stop requested: the grid point training now converges and is saved, then training stops.");
            else
                obj.UI.Status.Text = "Stopping after the current stage...";
                obj.log("This KpPredistortion version cannot stop inside a stage; stopping after the current stage.");
            end
        end

        function onSettingChanged(obj,~,evt,label,kind)
            old = KppTrainingApp.fmtVal(evt.PreviousValue);
            new = KppTrainingApp.fmtVal(evt.Value);
            if strcmp(old,new), return, end
            switch kind
                case 'kpp'
                    if isempty(obj.Kpp)
                        note = " (no file loaded: loading one replaces it with the file's value)";
                    elseif obj.IsBusy
                        note = " (training is running: applied at the start of the next run)";
                    else
                        obj.applySettingsToKpp();
                        note = " (applied to kpp; saved with it after the next training)";
                    end
                case 'stage'
                    note = " (set as kpp.ErrorThreshold when that stage starts)";
                otherwise
                    note = " (GUI setting)";
            end
            obj.log(sprintf("Settings: %s %s -> %s%s",label,old,new,note));
            obj.updateGridPreview();
        end

        function onToWorkspace(obj)
            if ~obj.requireKpp(), return, end
            assignin('base','kpp',obj.Kpp);
            obj.log("kpp is now in the base workspace (same object as the GUI's).");
        end

        function onBrowseFolder(obj)
            d = uigetdir(obj.UI.Folder.Value,'KppData folder');
            try, figure(obj.UI.Fig); catch, end
            if ~isequal(d,0)
                obj.UI.Folder.Value = d;
            end
        end

        function onApplySettings(obj)
            if ~obj.requireKpp(), return, end
            obj.applySettingsToKpp();
            obj.log("Settings applied to the loaded kpp (saved with it at the end of the next training).");
        end

        function onLoadFile(obj)
            [f,p] = uigetfile('*.mat','Load KppData file',char(obj.UI.Folder.Value));
            try, figure(obj.UI.Fig); catch, end
            if isequal(f,0), return, end
            obj.loadFile(string(fullfile(p,f)));
        end

        function onClear(obj,which)
            if ~obj.requireKpp(), return, end
            switch which
                case "mod",  m = 'ClearKpDataset';     what = 'ALL trained modulation waveforms (and their records)';
                case "ramp", m = 'ClearKpRampDataset'; what = 'ALL trained ramps';
                case "ref",  m = 'ClearKpRefDataset';  what = 'ALL static reference waveforms';
                case "pulse", m = 'ClearKpPulseDataset'; what = 'ALL trained KP2 pulse levels';
            end
            if ~ismethod(obj.Kpp,m)
                uialert(obj.UI.Fig,"This KpPredistortion version has no " + m + ".",'Not available');
                return
            end
            sel = uiconfirm(obj.UI.Fig,sprintf(['This deletes %s from the loaded object and saves a new file.\n' ...
                'Older files on disk are not touched. Continue?'],what),m, ...
                'Options',{'Delete','Cancel'},'DefaultOption',2,'Icon','warning');
            if ~strcmp(sel,'Delete'), return, end
            obj.runSimple(m,@() obj.Kpp.(m)());
        end

        function onDedupe(obj)
            if ~obj.requireKpp(), return, end
            if ~ismethod(obj.Kpp,'removeDuplicateEntries')
                uialert(obj.UI.Fig,['This KpPredistortion version has no removeDuplicateEntries. ' ...
                    'With the lookup fix, the newest copy is used anyway; duplicates only cost disk space.'],'Not available');
                return
            end
            sel = uiconfirm(obj.UI.Fig,'Keep only the newest copy of each training key, then save a new file?', ...
                'Remove duplicates','Options',{'Remove','Cancel'},'DefaultOption',2);
            if ~strcmp(sel,'Remove'), return, end
            obj.runSimple("removeDuplicateEntries",@() obj.dedupeAndSave());
        end

        function onUpdateRampDataset(obj)
            if ~obj.requireKpp(), return, end
            sel = uiconfirm(obj.UI.Fig,['UpdateKpRampDataset modifies the ramp dataset parameters to match new ' ...
                'ramp settings. Only run it once when adjusting them. Continue?'],'UpdateKpRampDataset', ...
                'Options',{'Run','Cancel'},'DefaultOption',2,'Icon','warning');
            if ~strcmp(sel,'Run'), return, end
            obj.runSimple("UpdateKpRampDataset",@() obj.Kpp.UpdateKpRampDataset());
        end

        function onPreview(obj)
            if ~obj.requireKpp(), return, end
            p = obj.previewParams();
            k = obj.Kpp;
            saved = struct('IsInverted',k.IsInverted,'InitialDepth',k.InitialDepth, ...
                'IsRampUpModulation',k.IsRampUpModulation,'BmTime',k.BmTime);
            restore = onCleanup(@() KppTrainingApp.setProps(k,saved)); %#ok<NASGU>
            obj.setBusy(true,"Building preview...");
            try
                k.IsInverted = p.IsInverted;      % exactly what kpControl sets
                k.InitialDepth = p.Vi;
                k.IsRampUpModulation = false;
                y = cell(1,2);
                msgs = strings(0,1);
                for ch = 1:2
                    [y{ch},txt] = KppTrainingApp.predictQuiet(k,ch,p);
                    if strlength(strtrim(txt)) > 0
                        msgs(end+1,1) = strtrim(string(txt)); %#ok<AGROW>
                    end
                end
                obj.plotPreview(y,p,msgs);
            catch ME
                obj.fail(ME);
            end
            obj.setBusy(false);
        end

        function onCopyCall(obj)
            p = obj.previewParams();
            s = sprintf(['wfl = kpControl(chIdx, %.10g, %.10g, %.10g, %.10g, %d, %.10g, %s, %.10g, %s, %.10g, %.10g, %s); ' ...
                '%% nCycle = round(modTime*f)'], p.V0, p.f, p.alpha, p.beta, p.nCycle, p.RampTime, ...
                KppTrainingApp.tf(p.IsInverted), p.Vi, KppTrainingApp.tf(p.IsBm), p.BmTime, p.Hold, KppTrainingApp.tf(p.IsRef));
            if p.IsPulse
                s = strrep(s, sprintf('%s); %%',KppTrainingApp.tf(p.IsRef)), ...
                    sprintf('%s, true, %.10g, %.10g); %%',KppTrainingApp.tf(p.IsRef),p.PulseTime,p.PulseDepth));
            end
            clipboard('copy',s);
            obj.log("Copied: " + s);
        end

        function onCheckTiming(obj)
            if ~obj.requireKpp(), return, end
            if ~ismethod(obj.Kpp,'checkKpTiming')
                uialert(obj.UI.Fig,'This KpPredistortion version has no checkKpTiming.','Not available');
                return
            end
            p = obj.previewParams();
            obj.setBusy(true,"Checking beam timing on the scope...");
            try
                obj.applySettingsToKpp();
                if ~obj.IsHardwareReady
                    obj.connectHardware();
                end
                dt = obj.Kpp.checkKpTiming(p.V0,p.f,p.alpha,p.beta);
                obj.log(sprintf("KP1-KP2 timing of the predicted waveforms @ %.3g MHz: %.1f ns",p.f/1e6,dt*1e9));
            catch ME
                obj.fail(ME);
            end
            obj.setBusy(false);
        end

        function onDisconnect(obj)
            if ~obj.requireKpp(), return, end
            obj.setBusy(true,"Disconnecting hardware...");
            try
                obj.disconnectHardware();
            catch ME
                obj.fail(ME);
            end
            obj.setBusy(false);
        end

        function onCheckPulse(obj)
            if ~obj.requireKpp(), return, end
            if ~ismethod(obj.Kpp,'checkKpPulse')
                uialert(obj.UI.Fig,'This KpPredistortion version has no checkKpPulse.','Not available');
                return
            end
            p = obj.previewParams();
            k = obj.Kpp;
            saved = struct('IsInverted',k.IsInverted,'InitialDepth',k.InitialDepth);
            restore = onCleanup(@() KppTrainingApp.setProps(k,saved)); %#ok<NASGU>
            obj.setBusy(true,"Checking the pulse on the scope...");
            r = [];
            try
                obj.applySettingsToKpp();
                if ~obj.IsHardwareReady
                    obj.connectHardware();
                end
                k.IsInverted = p.IsInverted;      % mod-end depths as kpControl computes them
                k.InitialDepth = p.Vi;
                r = k.checkKpPulse(p.V0,p.alpha,p.beta,p.RampTime,p.PulseTime,p.PulseDepth,false);
                obj.log(sprintf("Pulse check %.4g ns @ %+.4g Er: KP1 hold %.4g Er asked / ~%.4g measured, KP2 before %.4g / ~%.4g, KP2 pulse %.4g / ~%.4g (%s) -> effective ~%+.4g Er; KP2 pulse width %.1f ns", ...
                    p.PulseTime*1e9,p.PulseDepth,r.Depths(1),r.Er(1),r.Depths(2),r.Er(2),r.Depths(3),r.Er(3),r.LevelSource(2),r.EffDepth,r.PulseWidth*1e9));
                obj.log(sprintf("KP1-KP2 timing: turn-on %.1f ns (uncorrected), turn-off %.1f ns with %.1f ns applied (%s) -> suggested PulseSkew %.1f ns", ...
                    r.OnSkew*1e9,r.Residual*1e9,r.Applied*1e9,r.SkewSource,r.Skew*1e9));
            catch ME
                obj.fail(ME);
            end
            obj.setBusy(false);
            clear restore                         % IsInverted / InitialDepth back as they were
            if isempty(r) || ~isfinite(r.Skew), return, end
            sr = k.SamplingRateAwg;
            if ~isfield(r,'NShift')   % older checkKpPulse
                r.NShift = round(r.Applied*sr); r.SkewNominal = r.Applied;
            end
            nNew = round(r.Skew*sr);
            same = "";
            if nNew == r.NShift
                same = sprintf("\n(%.1f ns also rounds to %d AWG samples, so the waveform will not change",r.Skew*1e9,nNew);
                if r.SkewSource == "measureDelay"
                    same = same + "; it only stops following future measureDelay results";
                end
                same = same + ".)";
            end
            sel = uiconfirm(obj.UI.Fig,sprintf(['KP1 switch-off advance set to %.1f ns (%s = %.1f ns, rounded to %d AWG samples).\n' ...
                'KP1 photodiode shows its switch-off %.1f ns %s KP2''s.\n' ...
                'Adjust PulseSkew to %.1f ns to correct this? kpControl uses it once the object is saved to a new KppData file.%s'], ...
                r.Applied*1e9,r.SkewSource,r.SkewNominal*1e9,r.NShift,abs(r.Residual)*1e9, ...
                KppTrainingApp.ifelse(r.Residual >= 0,'after','before'),r.Skew*1e9,same),'Pulse timing', ...
                'Options',{'Apply and save file','Apply only','Keep current'},'DefaultOption',3);
            if strcmp(sel,'Keep current'), return, end
            old = obj.UI.PulseSkew.Value;
            obj.UI.PulseSkew.Value = sprintf('%.4g',r.Skew*1e9);
            obj.applySettingsToKpp();
            obj.log(sprintf("Settings: PulseSkew [ns] %s -> %s (from the pulse check)",old,obj.UI.PulseSkew.Value));
            if strcmp(sel,'Apply and save file')
                obj.runSimple("saveObj",@() obj.Kpp.saveObj());
            end
        end

        function onClose(obj)
            if obj.IsBusy
                uialert(obj.UI.Fig,'Training is running. Use "Stop after current step" and close when idle.','Busy');
                return
            end
            obj.savePrefs();
            % (NEW) release the instruments so the experiment can open them
            try
                obj.disconnectHardware();
            catch
            end
            delete(obj.UI.Fig);
        end
    end

    %% ============================== Running ===============================
    methods (Access = private)
        function runJobs(obj,jobsOrIdx,isQueue)
            obj.StopRequested = false;
            KppTrainingApp.setp(obj.Kpp,'IsStopRequested',false);
            KppTrainingApp.setp(obj.Kpp,'ProgressFcn',@(st) obj.onProgress(st));
            obj.setBusy(true,"Running...");
            tAll = tic;
            try
                obj.applySettingsToKpp();
                if ~obj.IsHardwareReady
                    obj.connectHardware();
                end
                if isQueue
                    for n = 1:numel(jobsOrIdx)
                        ii = jobsOrIdx(n);
                        obj.checkStop();
                        obj.CurJob = ii;
                        obj.initProgress(obj.Queue(ii));
                        obj.Queue(ii).Status = "running";
                        obj.Queue(ii).Progress = obj.progressText();
                        obj.refreshQueue();
                        obj.log(sprintf("=== Queue job %d of %d: %s",n,numel(jobsOrIdx),obj.jobSummary(obj.Queue(ii))));
                        try
                            obj.runJob(obj.Queue(ii));
                            obj.Queue(ii).Status = "done";
                        catch ME
                            if strcmp(ME.identifier,'KppApp:stopped')
                                obj.Queue(ii).Status = "stopped";
                            else
                                obj.Queue(ii).Status = "failed";
                            end
                            obj.refreshQueue();
                            rethrow(ME);
                        end
                        obj.refreshQueue();
                    end
                else
                    obj.CurJob = 0;
                    obj.initProgress(jobsOrIdx);
                    obj.log("=== " + obj.jobSummary(jobsOrIdx));
                    obj.runJob(jobsOrIdx);
                end
                obj.log(sprintf("All done in %.1f min.",toc(tAll)/60));
            catch ME
                if strcmp(ME.identifier,'KppApp:stopped')
                    obj.log(sprintf("Stopped by user after %.1f min.",toc(tAll)/60));
                else
                    obj.fail(ME);
                end
            end
            KppTrainingApp.setp(obj.Kpp,'IsStopRequested',false);
            KppTrainingApp.setp(obj.Kpp,'ProgressFcn',[]);
            obj.CurJob = 0;
            obj.CurStage = "";
            obj.refreshDataset();
            obj.savePrefs();
            obj.setBusy(false);
        end

        function runJob(obj,job)
            k = obj.Kpp;
            rampTime = job.RampTime;
            restore = onCleanup(@() KppTrainingApp.setProps(k,struct('RampTime',rampTime))); %#ok<NASGU>
            k.RampTime = rampTime;
            k.InitialDepth = job.Vi;
            k.IsGuessUsingOldData = job.GuessOld;
            k.IsOverride = job.IsCustom;
            switch job.Inversion
                case "Inverted",     invList = true;
                case "Non-inverted", invList = false;
                otherwise,           invList = [true false];
            end
            if job.IsCustom
                alphaUnique = unique(job.Alpha,'stable');
            end

            % 1. ramps (each inversion)
            if job.DoRamp
                for inv = invList
                    k.IsInverted = inv;
                    if job.IsCustom, k.AlphaListOverride = alphaUnique; end
                    obj.stage(sprintf("Ramp (%s, Vi = %g Er)",KppTrainingApp.invName(inv),job.Vi),"ramp", ...
                        @() k.getKpRampData(job.V0));
                end
            end
            % 2. bandmapping ramp-downs (each inversion)
            if job.DoBm
                for inv = invList
                    k.IsInverted = inv;
                    if job.IsCustom, k.AlphaListOverride = alphaUnique; end
                    k.RampTime = job.BmTime;
                    obj.stage(sprintf("BM ramp-down %g us (%s)",job.BmTime*1e6,KppTrainingApp.invName(inv)),"bm", ...
                        @() k.getKpRampData(job.V0,job.BmLowPass));
                    k.RampTime = rampTime;
                end
            end
            % 3. modulation (independent of inversion: once)
            k.IsInverted = invList(1);
            if job.DoMod
                if ~job.IsCustom || ~job.IsPaired
                    if job.IsCustom
                        k.AlphaListOverride = job.Alpha;
                        k.FrequencyListOverride = job.Freq;
                    end
                    obj.stage("Modulation","mod",@() k.getKpModData(job.V0));
                else
                    for ii = 1:numel(job.Alpha)
                        k.AlphaListOverride = job.Alpha(ii);
                        k.FrequencyListOverride = job.Freq(ii);
                        obj.stage(sprintf("Modulation pair %d/%d (alpha %.4g, f %.4g MHz)",ii,numel(job.Alpha), ...
                            job.Alpha(ii),job.Freq(ii)/1e6),"mod",@() k.getKpModData(job.V0));
                    end
                end
            end
            % 4. static reference (once)
            if job.DoRef
                if ~ismethod(k,'getKpRefData')
                    error('KppApp:noRef','This KpPredistortion version has no getKpRefData.');
                end
                if job.IsCustom, k.AlphaListOverride = alphaUnique; end
                obj.stage("Static reference","ref",@() k.getKpRefData(job.V0));
            end
            % 5. (NEW) KP2 pulse levels (each inversion: KP1's end depth depends on it)
            if KppTrainingApp.isOn(job.DoPulse)
                if ~ismethod(k,'getKpPulseData')
                    error('KppApp:noPulse','This KpPredistortion version has no getKpPulseData.');
                end
                if job.IsCustom, k.AlphaListOverride = alphaUnique; end
                for inv = invList
                    k.IsInverted = inv;
                    obj.stage(sprintf("KP2 pulse levels (%s, depths %s Er)",KppTrainingApp.invName(inv), ...
                        strjoin(string(job.PulseDepths)," ")),"pulse",@() k.getKpPulseData(job.V0,job.PulseDepths));
                end
            end
        end

        function stage(obj,name,key,fcn)
            k = obj.Kpp;
            KppTrainingApp.setp(k,'IsStopRequested',false); % before checkStop: a later press is kept
            obj.checkStop();
            switch key
                case {"ramp","bm"}, eth = obj.UI.EthRamp.Value;
                case {"ref","pulse"}, eth = obj.UI.EthRef.Value;
                otherwise,          eth = obj.UI.Eth.Value;
            end
            k.ErrorThreshold = eth;
            if obj.UI.ResetHw.Value
                k.setHardware;
                k.setHardware;
            end
            obj.CurStage = key;
            obj.startStageClock(key);
            obj.UI.Status.Text = "Running: " + name;
            obj.log(sprintf("-> %s (error threshold %.4g)",name,eth));
            drawnow;
            t = tic;
            fcn();
            obj.log(sprintf("   %s done (%.1f min)  [%s]",name,toc(t)/60,obj.progressText()));
        end

        function initProgress(obj,job)
            % Expected number of grid points per stage of this job
            nV0 = numel(job.V0);
            if job.IsCustom
                nAu = numel(unique(job.Alpha));
                if job.IsPaired, nMod = numel(job.Alpha); else, nMod = numel(job.Alpha)*numel(job.Freq); end
            else
                nG = round(obj.UI.NGrid.Value);
                nAu = nG;
                nMod = nG*nG;
            end
            nInv = 1 + (job.Inversion == "Both");
            keys = strings(1,0);
            tot = zeros(1,0);
            if job.DoRamp, keys(end+1) = "ramp"; tot(end+1) = nV0*nAu*nInv; end
            if job.DoBm,   keys(end+1) = "bm";   tot(end+1) = nV0*nAu*nInv; end
            if job.DoMod,  keys(end+1) = "mod";  tot(end+1) = nV0*nMod; end
            if job.DoRef,  keys(end+1) = "ref";  tot(end+1) = nV0*nAu; end
            if KppTrainingApp.isOn(job.DoPulse)   % at most this many (equal depths are trained once)
                keys(end+1) = "pulse"; tot(end+1) = nV0*nAu*nInv*2*numel(job.PulseDepths);
            end
            obj.Prog = struct('Keys',keys,'Done',zeros(size(tot)),'Total',tot, ...
                'T0',zeros(size(tot),'uint64'),'Started',false(size(tot)));
        end

        function startStageClock(obj,key)
            if isempty(obj.Prog), return, end
            i = find(obj.Prog.Keys == key,1);
            if ~isempty(i) && ~obj.Prog.Started(i)
                obj.Prog.T0(i) = tic;
                obj.Prog.Started(i) = true;
            end
        end

        function t = progressText(obj)
            t = "";
            if isempty(obj.Prog) || isempty(obj.Prog.Keys), return, end
            t = strjoin(obj.Prog.Keys + " " + obj.Prog.Done + "/" + obj.Prog.Total," | ");
        end

        function onProgress(obj,st)
            % Called by KpPredistortion after each trained grid point (ProgressFcn)
            if isempty(obj.Prog), return, end
            i = find(obj.Prog.Keys == obj.CurStage,1);
            if isempty(i), return, end
            obj.Prog.Done(i) = obj.Prog.Done(i) + 1;
            d = obj.Prog.Done(i);
            n = obj.Prog.Total(i);
            pt = sprintf("alpha %.4g",st.Alpha);
            if isfield(st,'F') && ~isnan(st.F)
                pt = pt + sprintf(", f %.4g MHz",st.F/1e6);
            end
            txt = sprintf("%s: point %d/%d (%s) | error KP1 %.2g, KP2 %.2g", ...
                KppTrainingApp.stageName(obj.CurStage),d,n,pt,st.Error(1),st.Error(end));
            if isfield(st,'Depth')   % (NEW) KP2 pulse levels
                txt = sprintf("%s: point %d/%d (KP2 %.4g Er) | error %.2g", ...
                    KppTrainingApp.stageName(obj.CurStage),d,n,st.Depth,st.Error(end));
            end
            if obj.Prog.Started(i) && n > d
                txt = txt + sprintf(" | ~%.1f min left in this stage",toc(obj.Prog.T0(i))/d*(n-d)/60);
            end
            obj.UI.Status.Text = txt;
            if obj.CurJob > 0 && obj.CurJob <= numel(obj.Queue)
                obj.Queue(obj.CurJob).Progress = obj.progressText();
                obj.refreshQueue();
            end
            drawnow limitrate;
        end

        function connectHardware(obj)
            k = obj.Kpp;
            obj.log("Connecting hardware (setHardware x2)...");
            k.setHardware;
            k.setHardware;
            pause(0.5);
            if obj.UI.MeasureDelay.Value
                obj.log(sprintf("Measuring delay (estimate %.3g / %.3g us)...", ...
                    k.DelayTimeEstimated(1)*1e6,k.DelayTimeEstimated(2)*1e6));
                k.measureDelay;
            end
            obj.IsHardwareReady = true;
            obj.UI.HwInfo.Text = "Hardware: connected " + string(datetime('now','Format','HH:mm')) + ...
                KppTrainingApp.ifelse(obj.UI.MeasureDelay.Value," (delay measured)"," (delay NOT measured this session)");
            obj.log("Hardware ready.");
        end

        function disconnectHardware(obj)
            % (NEW) Close the scope / AWG connections held by the loaded kpp
            k = obj.Kpp;
            if isempty(k), return, end
            if ismethod(k,'disconnectHardware')
                k.disconnectHardware();
            else
                % older class without the method: release the driver objects directly
                for name = ["Scope","PulseAwg","MainAwg"]
                    try
                        dev = k.(name);
                        if ~isempty(dev) && ismethod(dev,'disconnect'), dev.disconnect; end
                        if ~isempty(dev) && isa(dev,'handle') && isvalid(dev), delete(dev); end
                    catch
                    end
                end
            end
            wasReady = obj.IsHardwareReady;
            obj.IsHardwareReady = false;
            if isfield(obj.UI,'HwInfo') && isvalid(obj.UI.HwInfo)
                obj.UI.HwInfo.Text = "Hardware: disconnected " + string(datetime('now','Format','HH:mm')) + ...
                    " (Connect or Run reconnects)";
            end
            obj.log(KppTrainingApp.ifelse(wasReady,"Hardware disconnected.","Hardware disconnected (was not marked connected)."));
        end

        function runSimple(obj,name,fcn)
            obj.setBusy(true,"Running " + name + "...");
            try
                fcn();
                obj.log(name + " done.");
            catch ME
                obj.fail(ME);
            end
            obj.refreshDataset();
            obj.setBusy(false);
        end

        function dedupeAndSave(obj)
            obj.Kpp.removeDuplicateEntries;
            obj.Kpp.saveObj;
        end

        function checkStop(obj)
            drawnow;
            if obj.StopRequested
                error('KppApp:stopped','Stopped by user');
            end
        end
    end

    %% ============================ Jobs / form ============================
    methods (Access = private)
        function [job,msg] = jobFromForm(obj)
            job = [];
            msg = "";
            [V0,ok] = str2num(obj.UI.V0.Value); %#ok<ST2NM>
            if ~ok || isempty(V0) || any(~isfinite(V0)) || any(V0 <= 0)
                msg = "V0 must be one or more positive numbers.";
                return
            end
            j = KppTrainingApp.emptyJobs();
            j(1).V0 = V0(:).';
            j.Vi = obj.UI.Vi.Value;
            j.Inversion = string(obj.UI.Inversion.Value);
            j.RampTime = obj.UI.RampTime.Value * 1e-3;
            j.IsCustom = strcmp(obj.UI.GridSource.Value,'Custom lists');
            j.IsPaired = startsWith(obj.UI.Pairing.Value,'Paired');
            j.AlphaExpr = string(obj.UI.AlphaExpr.Value);
            j.FreqExpr = string(obj.UI.FreqExpr.Value);
            j.Alpha = [];
            j.Freq = [];
            j.DoRamp = obj.UI.DoRamp.Value;
            j.DoBm = obj.UI.DoBm.Value;
            j.DoMod = obj.UI.DoMod.Value;
            j.DoRef = obj.UI.DoRef.Value;
            j.DoPulse = obj.UI.DoPulse.Value;
            j.PulseDepths = [];
            j.BmTime = obj.UI.BmTime.Value * 1e-6;
            j.BmLowPass = obj.UI.BmLowPass.Value;
            j.GuessOld = obj.UI.GuessOld.Value;
            j.Status = "";
            j.Progress = "";
            if ~(j.DoRamp || j.DoBm || j.DoMod || j.DoRef || j.DoPulse)
                msg = "Tick at least one stage.";
                return
            end
            if j.DoPulse
                [pdl,okP] = str2num(obj.UI.PulseDepths.Value); %#ok<ST2NM>
                if ~okP || isempty(pdl) || any(~isfinite(pdl))
                    msg = "The pulse depth list could not be evaluated to numbers.";
                    return
                end
                j.PulseDepths = pdl(:).';
            end
            if j.IsCustom
                [a,okA] = str2num(char(j.AlphaExpr)); %#ok<ST2NM>
                [f,okF] = str2num(char(j.FreqExpr)); %#ok<ST2NM>
                if ~okA || isempty(a) || any(~isfinite(a)) || any(a <= 0)
                    msg = "The alpha list could not be evaluated to positive numbers.";
                    return
                end
                if (j.DoMod) && (~okF || isempty(f) || any(~isfinite(f)) || any(f <= 0))
                    msg = "The f list could not be evaluated to positive numbers.";
                    return
                end
                j.Alpha = a(:).';
                j.Freq = f(:).' * 1e6;
                if j.IsPaired && j.DoMod && numel(j.Alpha) ~= numel(j.Freq)
                    msg = sprintf("Paired mode needs lists of equal length (alpha: %d, f: %d).",numel(j.Alpha),numel(j.Freq));
                    return
                end
            end
            job = j;
        end

        function setFormFromJob(obj,j)
            obj.UI.V0.Value = strjoin(string(j.V0)," ");
            obj.UI.Vi.Value = j.Vi;
            obj.UI.Inversion.Value = char(j.Inversion);
            obj.UI.RampTime.Value = j.RampTime*1e3;
            obj.UI.GridSource.Value = KppTrainingApp.ifelse(j.IsCustom,'Custom lists','Phase-diagram default');
            obj.UI.Pairing.Value = KppTrainingApp.ifelse(j.IsPaired,'Paired (alpha(i) with f(i))','Grid (every alpha with every f)');
            obj.UI.AlphaExpr.Value = char(j.AlphaExpr);
            obj.UI.FreqExpr.Value = char(j.FreqExpr);
            obj.UI.DoRamp.Value = j.DoRamp;
            obj.UI.DoBm.Value = j.DoBm;
            obj.UI.DoMod.Value = j.DoMod;
            obj.UI.DoRef.Value = j.DoRef;
            obj.UI.DoPulse.Value = KppTrainingApp.isOn(j.DoPulse);
            if KppTrainingApp.isOn(j.DoPulse)
                obj.UI.PulseDepths.Value = char(strjoin(string(j.PulseDepths)," "));
            end
            obj.UI.BmTime.Value = j.BmTime*1e6;
            obj.UI.BmLowPass.Value = j.BmLowPass;
            obj.UI.GuessOld.Value = j.GuessOld;
            obj.updateGridPreview();
        end

        function s = jobSummary(~,j)
            st = strings(0);
            if j.DoRamp, st(end+1) = "ramp"; end
            if j.DoBm,   st(end+1) = "BM"; end
            if j.DoMod,  st(end+1) = "mod"; end
            if j.DoRef,  st(end+1) = "ref"; end
            if KppTrainingApp.isOn(j.DoPulse), st(end+1) = "pulse " + strjoin(string(j.PulseDepths)," "); end
            if j.IsCustom
                gridTxt = sprintf("alpha %s, f %s MHz%s",j.AlphaExpr,j.FreqExpr,KppTrainingApp.ifelse(j.IsPaired," (paired)",""));
            else
                gridTxt = "default grid";
            end
            s = sprintf("V0 %s, Vi %g, %s, %s, %s",strjoin(string(j.V0)," "),j.Vi,j.Inversion,gridTxt,strjoin(st,"+"));
        end

        function refreshQueue(obj)
            q = obj.Queue;
            d = cell(numel(q),12);
            for ii = 1:numel(q)
                j = q(ii);
                st = strings(0);
                if j.DoRamp, st(end+1) = "ramp"; end %#ok<AGROW>
                if j.DoBm,   st(end+1) = "BM"; end %#ok<AGROW>
                if j.DoMod,  st(end+1) = "mod"; end %#ok<AGROW>
                if j.DoRef,  st(end+1) = "ref"; end %#ok<AGROW>
                if KppTrainingApp.isOn(j.DoPulse), st(end+1) = "pulse"; end %#ok<AGROW>
                if j.IsCustom
                    a = char(j.AlphaExpr); f = char(j.FreqExpr); c = KppTrainingApp.ifelse(j.IsPaired,'paired','grid');
                else
                    a = 'default'; f = 'default'; c = 'default';
                end
                d(ii,:) = {ii,char(j.Status),char(j.Progress),char(strjoin(string(j.V0)," ")),j.Vi,char(j.Inversion), ...
                    j.RampTime*1e3,a,f,c,char(strjoin(st,"+")),KppTrainingApp.ifelse(j.GuessOld,'yes','no')};
            end
            obj.UI.QueueTable.Data = d;
        end

        function r = selectedQueueRows(obj)
            r = [];
            try
                sel = obj.UI.QueueTable.Selection;   % R2021b+
                if ~isempty(sel)
                    r = unique(sel(:,1)).';
                end
            catch
            end
            if isempty(r)
                uialert(obj.UI.Fig,'Select a row in the queue table first.','Queue');
            end
        end

        function updateGridPreview(obj)
            isCustom = strcmp(obj.UI.GridSource.Value,'Custom lists');
            obj.UI.AlphaExpr.Enable = isCustom;
            obj.UI.FreqExpr.Enable = isCustom;
            obj.UI.Pairing.Enable = isCustom;
            obj.UI.GridWarn.Text = "";
            V0 = str2num(obj.UI.V0.Value); %#ok<ST2NM>
            Vi = obj.UI.Vi.Value;
            beta = obj.UI.Beta.Value;
            if isCustom
                [a,okA] = str2num(obj.UI.AlphaExpr.Value); %#ok<ST2NM>
                [f,okF] = str2num(obj.UI.FreqExpr.Value); %#ok<ST2NM>
                if ~okA || isempty(a), obj.UI.GridInfo.Text = "alpha list: cannot evaluate"; return, end
                if ~okF || isempty(f), obj.UI.GridInfo.Text = "f list: cannot evaluate"; return, end
                if startsWith(obj.UI.Pairing.Value,'Paired')
                    if numel(a) ~= numel(f)
                        obj.UI.GridInfo.Text = sprintf("Paired needs equal lengths (alpha %d, f %d)",numel(a),numel(f));
                        return
                    end
                    n = numel(a);
                    txt = sprintf("%d paired points",n);
                else
                    n = numel(a)*numel(f);
                    txt = sprintf("%d alpha x %d f = %d points",numel(a),numel(f),n);
                end
                txt = txt + sprintf(" | alpha %.4g ... %.4g | f %.4g ... %.4g MHz",min(a),max(a),min(f),max(f));
            else
                a = [];
                txt = sprintf("Default grid: %d x %d over alpha up to %g, f %g ... %g MHz", ...
                    obj.UI.NGrid.Value,obj.UI.NGrid.Value,obj.UI.AlphaMax.Value,obj.UI.FMin.Value,obj.UI.FMax.Value);
            end
            if ~isempty(V0) && numel(V0) > 1
                txt = txt + sprintf(" | x %d V0 values",numel(V0));
            end
            obj.UI.GridInfo.Text = txt;
            % alpha must allow a real start phase: |(+-Vi/V0 - 1)/(alpha*beta)| <= 1
            if ~isempty(a) && ~isempty(V0) && beta > 0
                inv = obj.UI.Inversion.Value;
                aMin = 0;
                for v = V0(:).'
                    if ~strcmp(inv,'Non-inverted'), aMin = max(aMin,abs(-Vi/v - 1)/beta); end
                    if ~strcmp(inv,'Inverted'),     aMin = max(aMin,abs( Vi/v - 1)/beta); end
                end
                if any(a < aMin)
                    obj.UI.GridWarn.Text = sprintf(['alpha below %.3g cannot start the modulation at |V_eff| = Vi = %g Er ' ...
                        '(needs alpha*beta >= |Vi/V0 -+ 1|); KpPredistortion clips the phase for those points.'],aMin,Vi);
                end
            end
        end

        function updateNCycle(obj)
            n = round(obj.UI.PModTime.Value*1e-3 * obj.UI.Pf.Value*1e6);
            obj.UI.PNCycle.Text = sprintf("nCycle = round(modTime*f) = %d  (%.4g ms)",n,n/(obj.UI.Pf.Value*1e6)*1e3);
        end

        function p = previewParams(obj)
            p.V0 = obj.UI.PV0.Value;
            p.f = obj.UI.Pf.Value*1e6;
            p.alpha = obj.UI.PAlpha.Value;
            p.beta = obj.UI.PBeta.Value;
            p.ModTime = obj.UI.PModTime.Value*1e-3;
            p.nCycle = round(p.ModTime*p.f);
            p.RampTime = obj.UI.PRamp.Value*1e-3;
            p.IsInverted = obj.UI.PInv.Value;
            p.Vi = obj.UI.PVi.Value;
            p.Hold = obj.UI.PHold.Value*1e-3;
            p.IsRef = obj.UI.PRef.Value;
            p.IsBm = obj.UI.PBm.Value;
            p.BmTime = obj.UI.PBmTime.Value*1e-6;
            p.Zoom = obj.UI.PZoom.Value*1e-6;
            p.IsPulse = obj.UI.PPulse.Value;
            p.PulseTime = obj.UI.PPulseTime.Value*1e-6;
            p.PulseDepth = obj.UI.PPulseDepth.Value;
            p.ZoomAt = string(obj.UI.PZoomAt.Value);
            obj.updateNCycle();
        end

        function plotPreview(obj,y,p,msgs)
            sr = obj.Kpp.SamplingRateAwg;
            cols = [0.10 0.35 0.75; 0.85 0.33 0.10];
            ax = obj.UI.AxFull; cla(ax); hold(ax,'on');
            info = strings(0,1);
            for ch = 1:2
                v = double(y{ch}(:));
                n = numel(v);
                % Envelope: max/min of each block drawn as steps over that block (no
                % slanted lines between blocks), so transitions show at the right time
                blk = max(1,ceil(n/20000));
                m = floor(n/blk);
                vb = reshape(v(1:m*blk),blk,m);
                te = (0:m)*blk/sr*1e3;                       % block edges [ms]
                vmax = max(vb,[],1); vmin = min(vb,[],1);
                stairs(ax,te,[vmax vmax(end)],'Color',cols(ch,:));
                stairs(ax,te,[vmin vmin(end)],'Color',cols(ch,:),'HandleVisibility','off');
                vr = obj.Kpp.VoltageRange;
                flag = "";
                if max(v) > vr(2) || min(v) < vr(1), flag = "  <-- outside VoltageRange"; end
                info(end+1,1) = sprintf("KP%d: %d samples, %.4g ms, %.4g ... %.4g V%s", ...
                    ch,n,n/sr*1e3,min(v),max(v),flag); %#ok<AGROW>
            end
            hold(ax,'off'); legend(ax,{'KP1','KP2'},'Location','best');
            xlabel(ax,'t [ms]'); ylabel(ax,'AWG [V]'); title(ax,'Whole waveform (envelope)');

            % (NEW) lattice pulse: levels, samples and edge-timing trim per channel
            pulse = [];
            if p.IsPulse
                pulse = cell(1,2);
                for ch = 1:2
                    ws = warning('off','all');             % its warnings are already in the lookup text below
                    pulse{ch} = obj.Kpp.getKpPulseInfo(ch,p.V0,p.alpha,p.beta,p.IsRef,p.nCycle,p.PulseTime,p.PulseDepth);
                    warning(ws);
                    q = pulse{ch};
                    v = double(y{ch}(:));
                    lev = NaN;
                    if q.NOn > 0, lev = v(end - q.NOff); end   % the level actually in the waveform
                    src = q.LevelSource;
                    if ch == 1   % predictKp fills KP1's trained end level in itself
                        src = KppTrainingApp.ifelse(p.IsRef && p.nCycle > 0,"trained reference","trained ramp end");
                    end
                    info(end+1,1) = sprintf("KP%d after the mod: %.4g Er -> %.4g Er = %.5g V (%s) for %d samples (%.4g ns), then off (%.4g V) for %d samples", ...
                        ch,q.EndDepth(ch),q.Depth,lev,src,q.NOn,q.NOn/sr*1e9,q.OffLevel,q.NOff); %#ok<AGROW>
                end
                info(end+1,1) = sprintf("Pulse: V_KP2 - V_KP1 = %.4g - %.4g = %+.4g Er for %.4g ns (end of mod: %+.4g Er)", ...
                    pulse{2}.PulseDepths(2),pulse{2}.PulseDepths(1),p.PulseDepth,pulse{2}.PulseTime*1e9, ...
                    pulse{2}.EndDepth(2) - pulse{2}.EndDepth(1));
                info(end+1,1) = sprintf("Turn-off timing: KP1 switched off %d samples %s KP2 (KP1-KP2 skew %.4g ns from %s); the mod is not changed", ...
                    abs(pulse{1}.NShift),KppTrainingApp.ifelse(pulse{1}.NShift >= 0,"before","after"),pulse{1}.Skew*1e9,pulse{1}.SkewSource);
            end

            ax = obj.UI.AxZoom; cla(ax); hold(ax,'on');
            isPulseZoom = p.IsPulse && p.ZoomAt == "Pulse";
            if isPulseZoom
                % end of the mod = start of the KP2 pulse (same sample on both channels)
                t0 = (numel(y{2}) - pulse{2}.NOn - pulse{2}.NOff)/sr;
                xl = 't - pulse start [us]'; tl = 'Mod -> pulse -> lattices off';
            else
                t0 = p.RampTime + p.Hold;      % start of the mod / reference segment
                xl = 't - (ramp + hold) [us]'; tl = 'Junction into the modulation';
            end
            for ch = 1:2
                v = double(y{ch}(:));
                i0 = max(1,round((t0 - 0.3*p.Zoom)*sr)); i1 = min(numel(v),round((t0 + 0.7*p.Zoom)*sr));
                tt = ((i0:i1)-1)/sr;
                if isPulseZoom
                    stairs(ax,(tt - t0)*1e6,v(i0:i1),'Color',cols(ch,:));   % sample-and-hold, as the AWG plays it
                else
                    plot(ax,(tt - t0)*1e6,v(i0:i1),'Color',cols(ch,:));
                end
            end
            xline(ax,0,'k:');
            if isPulseZoom
                xline(ax,pulse{1}.PulseTime*1e6,'k:');
            end
            hold(ax,'off');
            xlabel(ax,xl); ylabel(ax,'AWG [V]'); title(ax,tl);

            seg = KppTrainingApp.ifelse(p.IsRef,"static reference","modulation");
            head = sprintf("ramp %.4g ms + hold %.4g ms + %s %d cycles (%.4g ms)%s", p.RampTime*1e3, p.Hold*1e3, ...
                seg, p.nCycle, p.nCycle/p.f*1e3, KppTrainingApp.ifelse(p.IsBm,sprintf(" + BM %.4g us",p.BmTime*1e6),""));
            if p.IsPulse
                head = head + sprintf(" + pulse %.4g ns at %+.4g Er (KP2 only) + off %.4g us", pulse{2}.PulseTime*1e9, p.PulseDepth, ...
                    obj.Kpp.PulseOffTime*1e6);
            end
            if isempty(msgs)
                msgs = "Lookup: all trained waveforms matched exactly.";
            end
            obj.UI.PInfo.Value = cellstr([head; info; msgs]);
            obj.log("Preview built: " + head);
        end
    end

    %% ============================ kpp / settings ============================
    methods (Access = private)
        function loadLatest(obj)
            folder = string(obj.UI.Folder.Value);
            try
                path = string(findLatestFile(folder));
            catch ME
                obj.fail(ME);
                return
            end
            obj.loadFile(path);
        end

        function loadFile(obj,path)
            obj.setBusy(true,"Loading " + path + " ...");
            obj.log("Loading " + path + " (large files take a while)...");
            drawnow;
            try
                try
                    k = loadVar(path,"kpp");
                catch
                    s = load(path,"kpp");
                    k = s.kpp;
                end
                if ~contains(class(k),'KpPredistortion')   % KpPredistortion or a renamed version
                    error('KppApp:badFile','The file does not contain a KpPredistortion object called kpp.');
                end
                if ~isempty(obj.Kpp) && obj.IsHardwareReady
                    obj.disconnectHardware();   % (NEW) don't leave the old object holding the instruments
                end
                obj.Kpp = k;
                obj.DataPath = path;
                obj.IsHardwareReady = false;
                obj.UI.HwInfo.Text = 'Hardware: not connected since loading this file';
                obj.readSettingsFromKpp();
                [~,name,ext] = fileparts(path);
                obj.UI.Fig.Name = "KP training - " + name + ext;
                obj.log("Loaded " + name + ext);
            catch ME
                obj.fail(ME);
            end
            obj.refreshDataset();
            obj.setBusy(false);
        end

        function readSettingsFromKpp(obj)
            k = obj.Kpp;
            if isempty(k), return, end
            u = obj.UI;
            u.UseCorr.Value = logical(KppTrainingApp.getp(k,'IsUseCorrection',1));
            c = KppTrainingApp.getp(k,'CorrFactor',[u.Corr1.Value u.Corr2.Value]);
            u.Corr1.Value = c(1); u.Corr2.Value = c(end);
            d = KppTrainingApp.getp(k,'DelayTimeEstimated',[u.Delay1.Value u.Delay2.Value]*1e-6);
            u.Delay1.Value = d(1)*1e6; u.Delay2.Value = d(end)*1e6;
            u.AlignTiming.Value = logical(KppTrainingApp.getp(k,'IsAlignBeamTiming',true));
            u.AlignTiming.Enable = isprop(k,'IsAlignBeamTiming');
            u.GenDb.Value = logical(KppTrainingApp.getp(k,'IsUseGenDatabase',0));
            u.Patience.Value = KppTrainingApp.getp(k,'NPatience',u.Patience.Value);
            u.Patience.Enable = isprop(k,'NPatience');
            u.FilterErr.Value = logical(KppTrainingApp.getp(k,'IsFilterError',true));
            u.FilterErr.Enable = isprop(k,'IsFilterError');
            u.FilterFreq.Value = KppTrainingApp.getp(k,'ErrorFilterFreq',u.FilterFreq.Value*1e6)/1e6;
            u.FilterFreq.Enable = isprop(k,'ErrorFilterFreq');
            u.EdgeTime.Value = KppTrainingApp.getp(k,'EdgeTime',u.EdgeTime.Value*1e-6)*1e6;
            u.EdgeTime.Enable = isprop(k,'EdgeTime');
            u.SaveHist.Value = logical(KppTrainingApp.getp(k,'IsSaveErrorHistory',false));
            u.SaveHist.Enable = isprop(k,'IsSaveErrorHistory');
            u.PlotEvery.Value = KppTrainingApp.getp(k,'PlotEvery',1);
            u.PlotEvery.Enable = isprop(k,'PlotEvery');
            u.AdaptGain.Value = logical(KppTrainingApp.getp(k,'IsAdaptiveGain',false));
            u.AdaptGain.Enable = isprop(k,'IsAdaptiveGain');
            u.GainTarget.Value = KppTrainingApp.getp(k,'AdaptiveGainTarget',0.8);
            u.GainTarget.Enable = isprop(k,'AdaptiveGainTarget');
            u.AlphaMax.Value = KppTrainingApp.getp(k,'AlphaMaximum',u.AlphaMax.Value);
            u.NGrid.Value = KppTrainingApp.getp(k,'NGrid',u.NGrid.Value);
            fr = KppTrainingApp.getp(k,'FrequencyRange',[u.FMin.Value u.FMax.Value]*1e6);
            u.FMin.Value = fr(1)/1e6; u.FMax.Value = fr(end)/1e6;
            u.Beta.Value = KppTrainingApp.getp(k,'Beta',u.Beta.Value);
            u.SineDur.Value = KppTrainingApp.getp(k,'SineDuration',u.SineDur.Value*1e-6)*1e6;
            u.PulseOff.Value = KppTrainingApp.getp(k,'PulseOffTime',u.PulseOff.Value*1e-6)*1e6;
            u.PulseOff.Enable = isprop(k,'PulseOffTime');
            u.PulseSkew.Value = KppTrainingApp.skewText(KppTrainingApp.getp(k,'PulseSkew',NaN));
            u.PulseSkew.Enable = isprop(k,'PulseSkew');
            hasPulse = ismethod(k,'getKpPulseInfo');
            u.PPulse.Enable = hasPulse;
            if ~hasPulse, u.PPulse.Value = false; end
            u.CheckPulse.Enable = ismethod(k,'checkKpPulse');
            u.PBeta.Value = u.Beta.Value;
            u.DoRef.Enable = ismethod(k,'getKpRefData');
            if ~ismethod(k,'getKpRefData'), u.DoRef.Value = false; end
            u.DoPulse.Enable = ismethod(k,'getKpPulseData');
            if ~ismethod(k,'getKpPulseData'), u.DoPulse.Value = false; end
            u.TrainedPulse.Value = logical(KppTrainingApp.getp(k,'IsTrainedPulseLevel',false));
            u.TrainedPulse.Enable = isprop(k,'IsTrainedPulseLevel');
            u.ClrPulse.Enable = ismethod(k,'ClearKpPulseDataset');
            u.PRef.Enable = ismethod(k,'predictKpRef');
            u.CheckTiming.Enable = ismethod(k,'checkKpTiming');
            u.Dedupe.Enable = ismethod(k,'removeDuplicateEntries');
            u.ClrRef.Enable = ismethod(k,'ClearKpRefDataset');
            obj.updateGridPreview();
        end

        function applySettingsToKpp(obj)
            k = obj.Kpp;
            u = obj.UI;
            KppTrainingApp.setp(k,'IsUseCorrection',double(u.UseCorr.Value));
            KppTrainingApp.setp(k,'CorrFactor',[u.Corr1.Value, u.Corr2.Value]);
            KppTrainingApp.setp(k,'DelayTimeEstimated',[u.Delay1.Value, u.Delay2.Value]*1e-6);
            KppTrainingApp.setp(k,'IsAlignBeamTiming',u.AlignTiming.Value);
            KppTrainingApp.setp(k,'IsUseGenDatabase',double(u.GenDb.Value));
            KppTrainingApp.setp(k,'ErrorThreshold',u.Eth.Value);
            KppTrainingApp.setp(k,'NPatience',u.Patience.Value);
            KppTrainingApp.setp(k,'IsFilterError',u.FilterErr.Value);
            KppTrainingApp.setp(k,'ErrorFilterFreq',u.FilterFreq.Value*1e6);
            KppTrainingApp.setp(k,'EdgeTime',u.EdgeTime.Value*1e-6);
            KppTrainingApp.setp(k,'IsSaveErrorHistory',u.SaveHist.Value);
            KppTrainingApp.setp(k,'PlotEvery',max(0,round(u.PlotEvery.Value)));
            KppTrainingApp.setp(k,'IsAdaptiveGain',u.AdaptGain.Value);
            KppTrainingApp.setp(k,'AdaptiveGainTarget',u.GainTarget.Value);
            KppTrainingApp.setp(k,'AlphaMaximum',u.AlphaMax.Value);
            KppTrainingApp.setp(k,'NGrid',round(u.NGrid.Value));
            KppTrainingApp.setp(k,'FrequencyRange',[u.FMin.Value, u.FMax.Value]*1e6);
            KppTrainingApp.setp(k,'Beta',u.Beta.Value);
            KppTrainingApp.setp(k,'SineDuration',u.SineDur.Value*1e-6);
            KppTrainingApp.setp(k,'PulseOffTime',u.PulseOff.Value*1e-6);
            KppTrainingApp.setp(k,'IsTrainedPulseLevel',u.TrainedPulse.Value);
            KppTrainingApp.setp(k,'PulseSkew',KppTrainingApp.skewValue(u.PulseSkew.Value));
            u.PulseSkew.Value = KppTrainingApp.skewText(KppTrainingApp.getp(k,'PulseSkew',NaN)); % show what is used
        end

        function refreshDataset(obj)
            k = obj.Kpp;
            if isempty(k)
                obj.UI.DsInfo.Text = 'No file loaded';
                return
            end
            [~,name,ext] = fileparts(obj.DataPath);
            D = k.Dataset;
            lines = "File: " + name + ext;
            try
                nm = numel(D(1).KpParameter); nr = numel(D(1).KpRampParameter);
                nref = 0;
                if isfield(D,'KpRefParameter') && iscell(D(1).KpRefParameter), nref = numel(D(1).KpRefParameter); end
                [mt,nmu] = KppTrainingApp.keyTable(D,'KpParameter','KpTrainInfo',[1 2 3 4],[1 1e-6 1 1]);
                [rt,nru] = KppTrainingApp.keyTable(D,'KpRampParameter','KpRampTrainInfo',1:6,[1 1 1 1 1 1e3]);
                obj.UI.ModTable.Data = mt;
                obj.UI.RampTable.Data = rt;
                [obj.UI.PulseTable.Data,npl] = KppTrainingApp.pulseTable(k);
                lines(end+1) = sprintf("Mod: %d entries (%d distinct points)   Ramp: %d entries (%d distinct)   Reference: %d entries   KP2 pulse levels: %d depths", ...
                    nm,nmu,nr,nru,nref,npl);
                lines(end+1) = sprintf("SamplingRateAwg %.4g MS/s, SineDuration %.4g us, Beta %g", ...
                    k.SamplingRateAwg/1e6,k.SineDuration*1e6,k.Beta);
            catch ME
                lines(end+1) = "Could not summarise the dataset: " + ME.message;
            end
            obj.UI.DsInfo.Text = strjoin(lines,newline);
        end

        function ok = requireKpp(obj)
            ok = ~isempty(obj.Kpp);
            if ~ok
                uialert(obj.UI.Fig,'Load a KppData file first (Dataset tab).','No kpp loaded');
            end
        end
    end

    %% ============================ Status / log / prefs ============================
    methods (Access = private)
        function setBusy(obj,tf,msg)
            obj.IsBusy = tf;
            u = obj.UI;
            btns = [u.Connect u.Disconnect u.RunNow u.RunQueue u.Preview u.CheckTiming u.CheckPulse u.LoadLatest u.LoadFile ...
                u.ClrMod u.ClrRamp u.ClrRef u.ClrPulse u.Dedupe u.UpdRamp u.QRemove u.QClear u.QLoad u.ToWs];
            if tf
                set(btns,'Enable','off');
                u.Stop.Enable = 'on';
                u.StopPoint.Enable = 'on';
                u.Lamp.Color = [0.95 0.65 0.1];
                if nargin > 2, u.Status.Text = msg; end
                u.Fig.Pointer = 'watch';
            else
                set(btns,'Enable','on');
                if ~isempty(obj.Kpp)    % keep features the loaded class lacks disabled
                    u.CheckTiming.Enable = ismethod(obj.Kpp,'checkKpTiming');
                    u.CheckPulse.Enable = ismethod(obj.Kpp,'checkKpPulse');
                    u.Dedupe.Enable = ismethod(obj.Kpp,'removeDuplicateEntries');
                    u.ClrRef.Enable = ismethod(obj.Kpp,'ClearKpRefDataset');
                    u.ClrPulse.Enable = ismethod(obj.Kpp,'ClearKpPulseDataset');
                end
                u.Stop.Enable = 'off';
                u.StopPoint.Enable = 'off';
                if ~strcmp(u.Status.Text,'Error - see log')
                    u.Lamp.Color = [0.2 0.75 0.3];
                    u.Status.Text = 'Idle';
                end
                u.Fig.Pointer = 'arrow';
            end
            drawnow;
        end

        function fail(obj,ME)
            where = "";
            if ~isempty(ME.stack)
                where = sprintf(" (%s, line %d)",ME.stack(1).name,ME.stack(1).line);
            end
            obj.log("ERROR: " + ME.message + where);
            obj.UI.Lamp.Color = [0.85 0.2 0.2];
            obj.UI.Status.Text = 'Error - see log';
            uialert(obj.UI.Fig,ME.message,'Error');
        end

        function log(obj,msg)
            line = "[" + string(datetime('now','Format','HH:mm:ss')) + "] " + string(msg);
            fprintf("[KP GUI] %s\n",msg);
            v = string(obj.UI.Log.Value);
            if isscalar(v) && v == "", v = strings(0,1); end
            v = [v(:); line];
            if numel(v) > 500, v = v(end-499:end); end
            obj.UI.Log.Value = cellstr(v);
            try
                scroll(obj.UI.Log,'bottom');
            catch
            end
            drawnow limitrate;
        end

        function savePrefs(obj)
            try
                u = obj.UI;
                s.Folder = u.Folder.Value; s.AutoLoad = u.AutoLoad.Value;
                s.V0 = u.V0.Value; s.Vi = u.Vi.Value; s.Inversion = u.Inversion.Value; s.RampTime = u.RampTime.Value;
                s.GridSource = u.GridSource.Value; s.AlphaExpr = u.AlphaExpr.Value; s.FreqExpr = u.FreqExpr.Value;
                s.Pairing = u.Pairing.Value; s.DoRamp = u.DoRamp.Value; s.DoBm = u.DoBm.Value;
                s.DoMod = u.DoMod.Value; s.DoRef = u.DoRef.Value; s.BmTime = u.BmTime.Value;
                s.DoPulse = u.DoPulse.Value; s.PulseDepths = u.PulseDepths.Value;
                s.BmLowPass = u.BmLowPass.Value; s.GuessOld = u.GuessOld.Value;
                s.MeasureDelay = u.MeasureDelay.Value; s.ResetHw = u.ResetHw.Value;
                s.EthRamp = u.EthRamp.Value; s.Eth = u.Eth.Value; s.EthRef = u.EthRef.Value;
                s.PV0 = u.PV0.Value; s.Pf = u.Pf.Value; s.PAlpha = u.PAlpha.Value; s.PModTime = u.PModTime.Value;
                s.PRamp = u.PRamp.Value; s.PInv = u.PInv.Value; s.PVi = u.PVi.Value; s.PHold = u.PHold.Value;
                s.PRef = u.PRef.Value; s.PBm = u.PBm.Value; s.PBmTime = u.PBmTime.Value; s.PZoom = u.PZoom.Value;
                s.PPulse = u.PPulse.Value; s.PPulseTime = u.PPulseTime.Value; s.PPulseDepth = u.PPulseDepth.Value;
                s.PZoomAt = u.PZoomAt.Value;
                s.Queue = obj.Queue;
                save(obj.PrefFile,'s');
            catch
            end
        end

        function loadPrefs(obj)
            if ~isfile(obj.PrefFile), return, end
            try
                tmp = load(obj.PrefFile,'s');
                s = tmp.s;
            catch
                return
            end
            u = obj.UI;
            names = fieldnames(s);
            for ii = 1:numel(names)
                n = names{ii};
                if strcmp(n,'Queue')
                    q = KppTrainingApp.normalizeJobs(s.Queue);
                    for jj = 1:numel(q)
                        if q(jj).Status == "running", q(jj).Status = "queued"; end
                    end
                    obj.Queue = q;
                elseif isfield(u,n)
                    try
                        u.(n).Value = s.(n);
                    catch
                    end
                end
            end
            obj.refreshQueue();
        end
    end

    %% ============================== Helpers ==============================
    methods (Static, Access = private)
        function j = emptyJobs()
            j = struct('V0',{},'Vi',{},'Inversion',{},'RampTime',{},'IsCustom',{},'IsPaired',{}, ...
                'AlphaExpr',{},'FreqExpr',{},'Alpha',{},'Freq',{},'DoRamp',{},'DoBm',{},'DoMod',{}, ...
                'DoRef',{},'BmTime',{},'BmLowPass',{},'GuessOld',{},'Status',{},'Progress',{}, ...
                'DoPulse',{},'PulseDepths',{});
        end

        function q = normalizeJobs(q)
            % Bring a saved queue to the current job fields (adds missing ones)
            t = KppTrainingApp.emptyJobs();
            f = fieldnames(t);
            out = t;
            for ii = 1:numel(q)
                j = struct();
                for jj = 1:numel(f)
                    if isfield(q,f{jj}), j.(f{jj}) = q(ii).(f{jj}); else, j.(f{jj}) = ""; end
                end
                out(ii) = j;
            end
            q = out;
        end

        function s = fmtVal(v)
            if islogical(v)
                s = KppTrainingApp.ifelse(v,'on','off');
            elseif isnumeric(v)
                s = sprintf('%.10g',v);
            else
                s = char(string(v));
            end
        end

        function n = stageName(key)
            switch key
                case "ramp", n = "Ramp";
                case "bm",   n = "BM ramp-down";
                case "mod",  n = "Modulation";
                case "ref",  n = "Reference";
                case "pulse", n = "KP2 pulse levels";
                otherwise,   n = string(key);
            end
        end

        function l = lab(g,r,text)
            l = uilabel(g,'Text',text);
            l.Layout.Row = r; l.Layout.Column = 1;
        end

        function f = num(g,r,v)
            f = uieditfield(g,'numeric','Value',v,'ValueDisplayFormat','%.10g'); % show every digit that is used
            f.Layout.Row = r; f.Layout.Column = 2;
        end

        function [a,b] = pair(g,r,v1,v2)
            h = uigridlayout(g,[1 2]); h.Padding = [0 0 0 0];
            h.Layout.Row = r; h.Layout.Column = [2 3];
            a = uieditfield(h,'numeric','Value',v1,'ValueDisplayFormat','%.10g');
            b = uieditfield(h,'numeric','Value',v2,'ValueDisplayFormat','%.10g');
        end

        function v = getp(k,name,default)
            if isprop(k,name) && ~isempty(k.(name))
                v = k.(name);
            else
                v = default;
            end
        end

        function setp(k,name,v)
            if isprop(k,name)
                k.(name) = v;
            end
        end

        function setProps(k,s)
            f = fieldnames(s);
            for ii = 1:numel(f)
                try
                    k.(f{ii}) = s.(f{ii});
                catch
                end
            end
        end

        function [y,txt] = predictQuiet(k,ch,p)
            % predictKp exactly as kpControl calls it; returns samples and any printed warnings
            w = [];
            if p.IsPulse
                txt = evalc('w = k.predictKp(ch,p.V0,p.f,p.alpha,p.beta,p.nCycle,p.RampTime,p.IsBm,1,p.BmTime,p.Hold,p.IsRef,true,p.PulseTime,p.PulseDepth);');
            elseif p.Hold > 0 || p.IsRef
                txt = evalc('w = k.predictKp(ch,p.V0,p.f,p.alpha,p.beta,p.nCycle,p.RampTime,p.IsBm,1,p.BmTime,p.Hold,p.IsRef);');
            else
                txt = evalc('w = k.predictKp(ch,p.V0,p.f,p.alpha,p.beta,p.nCycle,p.RampTime,p.IsBm,1,p.BmTime);');
            end
            y = w.Sample;
        end

        function [T,nUnique] = keyTable(D,pField,iField,rows,scale)
            % Distinct training keys (from KP1) with copy count, the entry the lookup uses
            % (newest), the best training error of KP1 and KP2 for that point, and timestamp
            T = cell(0,numel(rows)+5);
            nUnique = 0;
            A = KppTrainingApp.keyMatrix(D(1),pField,max(rows));
            if isempty(A), return, end
            A2 = [];
            if numel(D) > 1
                A2 = KppTrainingApp.keyMatrix(D(2),pField,max(rows));
            end
            [U,~,ic] = unique(A(:,rows),'rows');
            nUnique = size(U,1);
            T = cell(nUnique,numel(rows)+5);
            for ii = 1:nUnique
                idx = find(ic == ii);
                last = idx(end);
                [e1,when] = KppTrainingApp.recordOf(D(1),iField,last);
                e2 = 'n/a';
                if ~isempty(A2)
                    hit = find(all(A2(:,rows) == U(ii,:),2),1,'last');
                    if ~isempty(hit)
                        e2 = KppTrainingApp.recordOf(D(2),iField,hit);
                    end
                end
                T(ii,:) = [num2cell(U(ii,:).*scale), {numel(idx), last, e1, e2, when}];
            end
        end

        function A = keyMatrix(D,pField,minLen)
            % Keys as rows; [] if missing or of mixed length
            A = [];
            if ~isfield(D,pField) || isempty(D.(pField)), return, end
            P = D.(pField);
            lens = cellfun(@numel,P);
            if any(lens ~= lens(1)) || lens(1) < minLen, return, end
            A = cell2mat(reshape(P,1,[])).';
        end

        function [err,when] = recordOf(D,iField,idx)
            % Best training error (as text) and timestamp stored with entry idx
            err = 'n/a';
            when = 'no timestamp';
            if isfield(D,iField) && iscell(D.(iField)) && numel(D.(iField)) >= idx
                info = D.(iField){idx};
                if isstruct(info)
                    if isfield(info,'FinalError') && isnumeric(info.FinalError) && isscalar(info.FinalError)
                        err = sprintf('%.3g',info.FinalError);
                    end
                    if isfield(info,'Time'), when = info.Time; end
                end
            end
        end

        function s = tf(b)
            if b, s = 'true'; else, s = 'false'; end
        end

        function s = invName(inv)
            if inv, s = "inverted"; else, s = "non-inverted"; end
        end

        function tf = isOn(v)
            % true only for a logical/numeric true (queue entries saved before a field existed hold "")
            tf = (islogical(v) || isnumeric(v)) && isscalar(v) && v ~= 0;
        end

        function [T,n] = pulseTable(k)
            % Trained KP2 pulse levels: newest entry per depth
            T = cell(0,7); n = 0;
            D = k.Dataset;
            if numel(D) < 2 || ~isfield(D,'KpPulseParameter') || ~isfield(D,'KpPulseLevel') ...
                    || ~iscell(D(2).KpPulseParameter) || isempty(D(2).KpPulseParameter)
                return
            end
            P = D(2).KpPulseParameter; Lv = D(2).KpPulseLevel;
            m = min(numel(P),numel(Lv));
            d = nan(1,m);
            for ii = 1:m
                if isnumeric(P{ii}) && isscalar(P{ii}), d(ii) = P{ii}; end
            end
            [dU,~,ic] = unique(round(d(isfinite(d)),6));
            idxAll = find(isfinite(d));
            n = numel(dU);
            T = cell(n,7);
            for g = 1:n
                last = idxAll(find(ic == g,1,'last'));
                [e,when] = KppTrainingApp.recordOf(D(2),'KpPulseTrainInfo',last);
                cal = NaN;
                info = [];
                if isfield(D,'KpPulseTrainInfo') && iscell(D(2).KpPulseTrainInfo) && numel(D(2).KpPulseTrainInfo) >= last
                    info = D(2).KpPulseTrainInfo{last};
                end
                if isstruct(info) && isfield(info,'CalibrationLevel'), cal = info.CalibrationLevel; end
                T(g,:) = {dU(g), Lv{last}, cal, KppTrainingApp.requestText(info), last, e, when};
            end
        end

        function t = requestText(info)
            % Which settings need this KP2 depth (TrainInfo.Requests), e.g.
            % "V0 10, alpha 13.78, Vi 20 inv, +100; V0 10, alpha 13.78, reference, +100"
            t = 'n/a (trained before this was recorded)';
            if ~(isstruct(info) && isfield(info,'Requests') && isstruct(info.Requests))
                return
            end
            q = info.Requests;
            if isempty(q), t = 'depth only'; return, end
            parts = strings(1,numel(q));
            for ii = 1:numel(q)
                if q(ii).IsReference
                    st = "reference";
                elseif q(ii).IsInverted
                    st = sprintf("Vi %.4g inv",q(ii).Vi);
                else
                    st = sprintf("Vi %.4g non-inv",q(ii).Vi);
                end
                parts(ii) = sprintf("V0 %.4g, alpha %.4g, %s, %+.4g Er",q(ii).V0,q(ii).Alpha,st,q(ii).PulseDepth);
            end
            t = char(strjoin(parts,"; "));
        end

        function s = skewText(v)
            % PulseSkew [s] -> Settings text [ns]
            if isempty(v) || ~isfinite(v)
                s = 'auto';
            else
                s = sprintf('%.4g',v*1e9);
            end
        end

        function v = skewValue(txt)
            % Settings text [ns] -> PulseSkew [s]; 'auto' (or anything that is not a number) = NaN
            t = strtrim(lower(char(string(txt))));
            t = strtrim(erase(t,'ns'));
            v = str2double(t) * 1e-9;
            if ~isfinite(v)
                v = NaN;
            end
        end

        function out = ifelse(c,a,b)
            if c, out = a; else, out = b; end
        end
    end
end