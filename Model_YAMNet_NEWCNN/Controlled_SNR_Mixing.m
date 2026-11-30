% =========================================================================
% Unified Interactive Siren & SNR Tester (Dual External Noise Files + File Display)
% =========================================================================
clear; clc; close all;

modelPath = 'C:\Users\David Ehab\Downloads\New Model\Model_YAMNet_NEWCNN\Model_YAMNet_NEWCNN.mat';
assert(isfile(modelPath), 'Model file not found: %s', modelPath);

fprintf('Loading YAMNet and the trained classifier...\n');
load(modelPath, 'trainedNet', 'sirenCol');

netYAM = audioPretrainedNetwork("yamnet");
gapIdx = find(arrayfun(@(l) isa(l, 'nnet.cnn.layer.GlobalAveragePooling2DLayer'), netYAM.Layers), 1, 'last');
featLayer = netYAM.Layers(gapIdx).Name;

fsTarget            = 22050;
maxWinSamples       = round(2.2 * fsTarget); % نافذة أقصر لاستجابة أسرع
minActiveSamples    = round(1 * fsTarget);   % الحد الأدنى لبدء التوقع (إطار YAMNet كامل)
stepTime            = 0.20;                  % تحديث كل 200 مللي ثانية
stepSamples         = round(stepTime * fsTarget);
consecutiveRequired = 2;
silenceRMSThresh    = 0.0005;
minPeakGate         = 0.0020;

% تصميم فلتر Bandpass لعزل ترددات السرينة (450 Hz - 4500 Hz)
[bFilt, aFilt] = butter(4, [450 4500] / (fsTarget / 2), 'bandpass');

% State variables
cleanAudio     = zeros(maxWinSamples, 1);
noiseAudio1    = [];
noiseAudio2    = [];
P_sig          = 0.01;
P_nz1          = 0.01;
P_nz2          = 0.01;
fileName       = 'None';
noiseFileName1 = 'None';
noiseFileName2 = 'None';
isPlaying      = false;
stepIdx        = 1;
numSteps       = floor(maxWinSamples / stepSamples);
totalDuration  = 3.0;
resetBuffer    = true;

dummyS = yamnetPreprocess(zeros(minActiveSamples, 1), fsTarget);
[tFrames, nBands] = size(dummyS(:,:,1,1));

% =========================================================================
% Build GUI and Interactive Controls
% =========================================================================
fig = figure('Color', 'w', 'Position', [60, 40, 1150, 790], ...
    'Name', 'Interactive Siren Detection & SNR Lab (-10 dB to +10 dB) [Dual Noise]', ...
    'NumberTitle', 'off', 'UserData', '');

% 1. Mel-Spectrogram
subplot('Position', [0.07, 0.76, 0.88, 0.19]);
hImg = imagesc(1:tFrames, 1:nBands, repmat(-7, nBands, tFrames));
axis xy; colormap(jet); colorbar; caxis([-7, 3]);
hSpecTitle = title('Click "Select Video / Audio" to start testing', 'FontSize', 11, 'FontWeight', 'bold');
ylabel('Mel Band (1-64)');

% 2. Real-time Probability Bar
subplot('Position', [0.07, 0.54, 0.88, 0.15]);
hBar = bar(1, 0, 0.25, 'FaceColor', [0.2 0.6 0.2]);
ylim([0 100]); xlim([0.5 1.5]); hold on;
hThreshLine = yline(50, '--r', 'Threshold (50%)', 'LineWidth', 2.0, 'FontWeight', 'bold');
ylabel('Siren Prob (%)'); set(gca, 'XTick', []);
hStatus = title('Waiting to load a file...', 'FontSize', 12, 'FontWeight', 'bold', 'Color', [0.4 0.4 0.4]);
grid on;

% 3. Detection Timeline Plot
axTimeline = subplot('Position', [0.07, 0.29, 0.88, 0.18]);
hTimeline = plot(nan, nan, '-b', 'LineWidth', 1.8); hold on;
hConfirmedPts = plot(nan, nan, 'ro', 'MarkerFaceColor', 'r', 'MarkerSize', 6);
hTimelineThresh = yline(50, '--r', 'LineWidth', 1.2);
xlim([0, 3]); ylim([0 105]);
xlabel('Time in File (seconds)', 'FontWeight', 'bold');
ylabel('Prob (%)', 'FontWeight', 'bold');
title('Siren Detection Probability Timeline', 'FontSize', 10);
grid on;

% 4. Bottom Control Panel (Expanded cleanly for File Names Bar + 2 Noise Buttons)
pnl = uipanel('Parent', fig, 'Position', [0.03, 0.015, 0.94, 0.215], ...
    'BackgroundColor', [0.95 0.96 0.98], 'Title', 'Live Control Panel');

% Row 1: Loaded File Names Display Bar
hFilesDisplay = uicontrol(pnl, 'Style', 'text', ...
    'String', '📂 Main Audio: None    |    🔊 Noise 1: None    |    🔊 Noise 2: None', ...
    'Units', 'normalized', 'Position', [0.01, 0.69, 0.98, 0.25], ...
    'BackgroundColor', [0.89 0.92 0.97], 'ForegroundColor', [0.08 0.18 0.38], ...
    'FontSize', 9.5, 'FontWeight', 'bold', 'HorizontalAlignment', 'left');

% Row 2: File & Playback Buttons
uicontrol(pnl, 'Style', 'pushbutton', 'String', '📂 Main Audio', ...
    'Units', 'normalized', 'Position', [0.010, 0.36, 0.130, 0.28], ...
    'FontWeight', 'bold', 'FontSize', 9, ...
    'Callback', @(~,~) set(fig, 'UserData', 'load_main'));

hNoiseMode = uicontrol(pnl, 'Style', 'popupmenu', ...
    'String', {'AWGN (Synthetic Noise)', 'External Noise Files (1 or 2)'}, ...
    'Units', 'normalized', 'Position', [0.145, 0.36, 0.185, 0.27], ...
    'FontWeight', 'bold', 'FontSize', 8.8, ...
    'Callback', @(~,~) set(fig, 'UserData', 'mode_change'));

uicontrol(pnl, 'Style', 'pushbutton', 'String', '🔊 Noise 1', ...
    'Units', 'normalized', 'Position', [0.335, 0.36, 0.110, 0.28], ...
    'FontWeight', 'bold', 'FontSize', 9, ...
    'Callback', @(~,~) set(fig, 'UserData', 'load_noise1'));

uicontrol(pnl, 'Style', 'pushbutton', 'String', '🔊 Noise 2', ...
    'Units', 'normalized', 'Position', [0.450, 0.36, 0.110, 0.28], ...
    'FontWeight', 'bold', 'FontSize', 9, ...
    'Callback', @(~,~) set(fig, 'UserData', 'load_noise2'));

uicontrol(pnl, 'Style', 'pushbutton', 'String', '✖ Clear Noise', ...
    'Units', 'normalized', 'Position', [0.565, 0.36, 0.095, 0.28], ...
    'FontWeight', 'bold', 'FontSize', 8.5, ...
    'Callback', @(~,~) set(fig, 'UserData', 'clear_noise'));

hChkNoise = uicontrol(pnl, 'Style', 'checkbox', 'String', 'Enable Noise', ...
    'Units', 'normalized', 'Position', [0.668, 0.38, 0.115, 0.24], ...
    'BackgroundColor', [0.95 0.96 0.98], 'FontWeight', 'bold', 'Value', 1);

hBtnPlay = uicontrol(pnl, 'Style', 'pushbutton', 'String', '⏸ Pause', ...
    'Units', 'normalized', 'Position', [0.788, 0.36, 0.080, 0.28], ...
    'FontWeight', 'bold', ...
    'Callback', @(~,~) set(fig, 'UserData', 'toggle_play'));

uicontrol(pnl, 'Style', 'pushbutton', 'String', '⏮ Restart', ...
    'Units', 'normalized', 'Position', [0.873, 0.36, 0.068, 0.28], ...
    'FontWeight', 'bold', ...
    'Callback', @(~,~) set(fig, 'UserData', 'restart'));

hChkLoop = uicontrol(pnl, 'Style', 'checkbox', 'String', 'Loop', ...
    'Units', 'normalized', 'Position', [0.945, 0.38, 0.050, 0.24], ...
    'BackgroundColor', [0.95 0.96 0.98], 'FontWeight', 'bold', 'Value', 1);

% Row 3: SNR & Threshold Sliders
hSnrLabel = uicontrol(pnl, 'Style', 'text', 'String', 'SNR: -5 dB', ...
    'Units', 'normalized', 'Position', [0.015, 0.04, 0.21, 0.26], ...
    'BackgroundColor', [0.95 0.96 0.98], 'ForegroundColor', [0.0 0.30 0.70], ...
    'FontSize', 12.5, 'FontWeight', 'bold', 'HorizontalAlignment', 'left');

hSnrSlider = uicontrol(pnl, 'Style', 'slider', 'Min', -10, 'Max', 10, 'Value', -5, ...
    'Units', 'normalized', 'Position', [0.23, 0.07, 0.25, 0.22], ...
    'SliderStep', [1/20, 5/20]);

hThLabel = uicontrol(pnl, 'Style', 'text', 'String', 'Decision Threshold: 50%', ...
    'Units', 'normalized', 'Position', [0.52, 0.06, 0.21, 0.23], ...
    'BackgroundColor', [0.95 0.96 0.98], 'FontWeight', 'bold', 'HorizontalAlignment', 'left');

hThSlider = uicontrol(pnl, 'Style', 'slider', 'Min', 0.10, 'Max', 0.95, 'Value', 0.50, ...
    'Units', 'normalized', 'Position', [0.735, 0.07, 0.245, 0.22], ...
    'SliderStep', [0.05/0.85, 0.10/0.85]);

% =========================================================================
% Playback and Analysis Loop
% =========================================================================
speakerOut       = audioDeviceWriter('SampleRate', fsTarget);
audioBuffer      = [];
consecutiveCount = 0;
timeHistory      = [];
probHistory      = [];
detHistory       = [];

while ishandle(fig)
    currSNR    = round(get(hSnrSlider, 'Value'));
    currThresh = get(hThSlider, 'Value');
    set(hSnrLabel, 'String', sprintf('SNR: %+d dB', currSNR));
    set(hThLabel, 'String', sprintf('Decision Threshold: %.0f%%', currThresh * 100));
    set(hThreshLine, 'Value', currThresh * 100, 'Label', sprintf('Threshold (%.0f%%)', currThresh * 100));
    set(hTimelineThresh, 'Value', currThresh * 100);
    
    cmd = get(fig, 'UserData');
    if ~isempty(cmd)
        set(fig, 'UserData', '');
        switch cmd
            case 'load_main'
                [fName, fPath] = uigetfile( ...
                    {'*.wav;*.mp3;*.m4a;*.mp4;*.avi;*.mov;*.flac;*.ogg', 'Audio & Video Files'; '*.*', 'All Files'}, ...
                    'Select Main Video or Audio File');
                if ishandle(fig), figure(fig); end
                if ~isequal(fName, 0)
                    [x, fs] = audioread(fullfile(fPath, fName));
                    x = mean(x, 2);
                    if fs ~= fsTarget, x = resample(x, fsTarget, fs); end
                    if length(x) < maxWinSamples
                        x = [x; zeros(maxWinSamples - length(x), 1)];
                    end
                    if max(abs(x)) > 0, x = 0.85 * (x / max(abs(x))); end
                    
                    activeX = x(abs(x) > 0.05 * max(abs(x)));
                    if isempty(activeX), activeX = x; end
                    
                    cleanAudio    = x;
                    P_sig         = max(mean(activeX.^2), 1e-8);
                    fileName      = fName;
                    totalDuration = length(x) / fsTarget;
                    numSteps      = floor(length(x) / stepSamples);
                    stepIdx       = 1;
                    resetBuffer   = true;
                    isPlaying     = true;
                    set(hBtnPlay, 'String', '⏸ Pause');
                    set(hFilesDisplay, 'String', sprintf('📂 Main Audio: %s    |    🔊 Noise 1: %s    |    🔊 Noise 2: %s', ...
                        fileName, noiseFileName1, noiseFileName2));
                end
                
            case 'mode_change'
                if get(hNoiseMode, 'Value') == 2 && isempty(noiseAudio1) && isempty(noiseAudio2)
                    set(fig, 'UserData', 'load_noise1');
                end
                
            case 'load_noise1'
                [fName, fPath] = uigetfile( ...
                    {'*.wav;*.mp3;*.m4a;*.mp4;*.flac;*.ogg', 'Noise 1 Audio/Video Files'; '*.*', 'All Files'}, ...
                    'Select External Noise File 1');
                if ishandle(fig), figure(fig); end
                if isequal(fName, 0)
                    if isempty(noiseAudio1) && isempty(noiseAudio2)
                        set(hNoiseMode, 'Value', 1);
                    end
                else
                    [nz, fs] = audioread(fullfile(fPath, fName));
                    nz = mean(nz, 2);
                    if fs ~= fsTarget, nz = resample(nz, fsTarget, fs); end
                    if max(abs(nz)) > 0, nz = 0.85 * (nz / max(abs(nz))); end
                    
                    activeNz = nz(abs(nz) > 0.05 * max(abs(nz)));
                    if isempty(activeNz), activeNz = nz; end
                    
                    noiseAudio1    = nz;
                    P_nz1          = max(mean(activeNz.^2), 1e-8);
                    noiseFileName1 = fName;
                    set(hNoiseMode, 'Value', 2);
                    set(hChkNoise, 'Value', 1);
                    set(hFilesDisplay, 'String', sprintf('📂 Main Audio: %s    |    🔊 Noise 1: %s    |    🔊 Noise 2: %s', ...
                        fileName, noiseFileName1, noiseFileName2));
                end
                
            case 'load_noise2'
                [fName, fPath] = uigetfile( ...
                    {'*.wav;*.mp3;*.m4a;*.mp4;*.flac;*.ogg', 'Noise 2 Audio/Video Files'; '*.*', 'All Files'}, ...
                    'Select External Noise File 2');
                if ishandle(fig), figure(fig); end
                if isequal(fName, 0)
                    if isempty(noiseAudio1) && isempty(noiseAudio2)
                        set(hNoiseMode, 'Value', 1);
                    end
                else
                    [nz, fs] = audioread(fullfile(fPath, fName));
                    nz = mean(nz, 2);
                    if fs ~= fsTarget, nz = resample(nz, fsTarget, fs); end
                    if max(abs(nz)) > 0, nz = 0.85 * (nz / max(abs(nz))); end
                    
                    activeNz = nz(abs(nz) > 0.05 * max(abs(nz)));
                    if isempty(activeNz), activeNz = nz; end
                    
                    noiseAudio2    = nz;
                    P_nz2          = max(mean(activeNz.^2), 1e-8);
                    noiseFileName2 = fName;
                    set(hNoiseMode, 'Value', 2);
                    set(hChkNoise, 'Value', 1);
                    set(hFilesDisplay, 'String', sprintf('📂 Main Audio: %s    |    🔊 Noise 1: %s    |    🔊 Noise 2: %s', ...
                        fileName, noiseFileName1, noiseFileName2));
                end
                
            case 'clear_noise'
                noiseAudio1    = [];
                noiseAudio2    = [];
                noiseFileName1 = 'None';
                noiseFileName2 = 'None';
                set(hNoiseMode, 'Value', 1);
                set(hFilesDisplay, 'String', sprintf('📂 Main Audio: %s    |    🔊 Noise 1: None    |    🔊 Noise 2: None', fileName));
                
            case 'toggle_play'
                isPlaying = ~isPlaying;
                if isPlaying
                    set(hBtnPlay, 'String', '⏸ Pause');
                else
                    set(hBtnPlay, 'String', '▶ Play');
                end
                
            case 'restart'
                stepIdx     = 1;
                resetBuffer = true;
                isPlaying   = true;
                set(hBtnPlay, 'String', '⏸ Pause');
        end
    end
    
    if ~ishandle(fig)
        break;
    end
    
    if ~isPlaying
        pause(0.05);
        drawnow;
        continue;
    end
    
    if resetBuffer
        audioBuffer      = []; % يبدأ فارغاً لعدم تلويث التحليل بالأصفار
        consecutiveCount = 0;
        timeHistory      = nan(1, numSteps);
        probHistory      = nan(1, numSteps);
        detHistory       = nan(1, numSteps);
        xlim(axTimeline, [0, max(totalDuration, 1)]);
        resetBuffer      = false;
    end
    
    if stepIdx > numSteps
        if get(hChkLoop, 'Value') == 1
            stepIdx = 1;
            resetBuffer = true;
            continue;
        else
            isPlaying = false;
            set(hBtnPlay, 'String', '▶ Play');
            continue;
        end
    end
    
    idxStart   = (stepIdx - 1) * stepSamples + 1;
    idxEnd     = idxStart + stepSamples - 1;
    cleanFrame = cleanAudio(idxStart:idxEnd);
    
    useNoise  = (get(hChkNoise, 'Value') == 1);
    noiseMode = get(hNoiseMode, 'Value');
    hasNz1    = ~isempty(noiseAudio1);
    hasNz2    = ~isempty(noiseAudio2);
    
    if useNoise && noiseMode == 1
        nzFrame   = randn(size(cleanFrame));
        alpha     = sqrt(P_sig / (1.0 * 10^(currSNR / 10)));
        rawMix    = cleanFrame + alpha * nzFrame;
        playFrame = rawMix / max(1.0, 0.85 + 3 * alpha);
        noiseTag  = sprintf('AWGN (%+d dB)', currSNR);
        
    elseif useNoise && noiseMode == 2 && (hasNz1 || hasNz2)
        if hasNz1 && hasNz2
            % استخراج شريحة من الملف الأول والثاني وخلطهما مع الحفاظ على دقة الـ SNR
            nzLen1   = length(noiseAudio1);
            nzStart1 = mod(idxStart - 1, nzLen1) + 1;
            nzIdx1   = mod((nzStart1 : nzStart1 + stepSamples - 1) - 1, nzLen1) + 1;
            nzFrame1 = noiseAudio1(nzIdx1);
            
            nzLen2   = length(noiseAudio2);
            nzStart2 = mod(idxStart - 1, nzLen2) + 1;
            nzIdx2   = mod((nzStart2 : nzStart2 + stepSamples - 1) - 1, nzLen2) + 1;
            nzFrame2 = noiseAudio2(nzIdx2);
            
            % توزيع طاقة الضوضاء بالتساوي بين الملفين ليظل مجموعهما مطابقاً لـ currSNR
            alpha1    = sqrt(P_sig / (2 * P_nz1 * 10^(currSNR / 10)));
            alpha2    = sqrt(P_sig / (2 * P_nz2 * 10^(currSNR / 10)));
            rawMix    = cleanFrame + alpha1 * nzFrame1 + alpha2 * nzFrame2;
            playFrame = rawMix / max(1.0, 0.85 * (1 + alpha1 + alpha2));
            noiseTag  = sprintf('Dual Noise [%s + %s] (%+d dB)', noiseFileName1, noiseFileName2, currSNR);
            
        elseif hasNz1
            nzLen1   = length(noiseAudio1);
            nzStart1 = mod(idxStart - 1, nzLen1) + 1;
            nzIdx1   = mod((nzStart1 : nzStart1 + stepSamples - 1) - 1, nzLen1) + 1;
            nzFrame1 = noiseAudio1(nzIdx1);
            
            alpha     = sqrt(P_sig / (P_nz1 * 10^(currSNR / 10)));
            rawMix    = cleanFrame + alpha * nzFrame1;
            playFrame = rawMix / max(1.0, 0.85 * (1 + alpha));
            noiseTag  = sprintf('Noise 1 [%s] (%+d dB)', noiseFileName1, currSNR);
            
        else
            nzLen2   = length(noiseAudio2);
            nzStart2 = mod(idxStart - 1, nzLen2) + 1;
            nzIdx2   = mod((nzStart2 : nzStart2 + stepSamples - 1) - 1, nzLen2) + 1;
            nzFrame2 = noiseAudio2(nzIdx2);
            
            alpha     = sqrt(P_sig / (P_nz2 * 10^(currSNR / 10)));
            rawMix    = cleanFrame + alpha * nzFrame2;
            playFrame = rawMix / max(1.0, 0.85 * (1 + alpha));
            noiseTag  = sprintf('Noise 2 [%s] (%+d dB)', noiseFileName2, currSNR);
        end
    else
        playFrame = cleanFrame;
        noiseTag  = 'Clean Audio (No Noise)';
    end
    
    speakerOut(playFrame);
    
    tStart = tic;
    
    % تجميع الصوت ديناميكياً دون حشو بأصفار
    audioBuffer = [audioBuffer; playFrame];
    if length(audioBuffer) > maxWinSamples
        audioBuffer = audioBuffer(end - maxWinSamples + 1 : end);
    end
    
    newFrameRMS = rms(playFrame);
    pkBuffer = max(abs(audioBuffer));
    
    if (newFrameRMS < silenceRMSThresh) || (pkBuffer < minPeakGate)
        pSiren = 0;
        consecutiveCount = max(0, consecutiveCount - 1);
        set(hImg, 'CData', repmat(-7, nBands, tFrames));
    else
        % تجهيز الإشارة للتحليل: إذا كانت أقصر من 0.96 ثانية نكررها مؤقتاً بدل الأصفار
        if length(audioBuffer) < minActiveSamples
            repFactor = ceil(minActiveSamples / length(audioBuffer));
            procAudio = repmat(audioBuffer, repFactor, 1);
            procAudio = procAudio(1:minActiveSamples);
        else
            procAudio = audioBuffer;
        end
        
        % تطبيق الفلتر الترددي لعزل ترددات السرينة وتقليل الضوضاء
        procAudio = filtfilt(bFilt, aFilt, double(procAudio));
        
        pkProc = max(abs(procAudio));
        if pkProc > 0
            audioNorm = procAudio / pkProc;
        else
            audioNorm = procAudio;
        end
        
        S = yamnetPreprocess(audioNorm, fsTarget);
        if ndims(S) < 4
            S = reshape(S, size(S, 1), size(S, 2), 1, []);
        end
        set(hImg, 'CData', double(S(:,:, 1, end))');
        
        emb = extractdata(predict(netYAM, dlarray(single(S), 'SSCB'), 'Outputs', featLayer));
        emb = reshape(emb, 1024, []);
        featVec = single([mean(emb, 2)', max(emb, [], 2)']);
        
        scores = predict(trainedNet, featVec);
        pSiren = double(scores(sirenCol));
        
        if pSiren >= currThresh
            consecutiveCount = min(consecutiveRequired + 1, consecutiveCount + 1);
        else
            consecutiveCount = max(0, consecutiveCount - 1);
        end
    end
    
    latencyMs   = toc(tStart) * 1000;
    currentTime = idxEnd / fsTarget;
    pct         = pSiren * 100;
    isConfirmed = (consecutiveCount >= consecutiveRequired);
    
    timeHistory(stepIdx) = currentTime;
    probHistory(stepIdx) = pct;
    if isConfirmed
        detHistory(stepIdx) = pct;
    else
        detHistory(stepIdx) = nan;
    end
    
    set(hSpecTitle, 'String', sprintf('Main: %s | %s | Time: %.1f / %.1f s | Inference: %.1f ms', ...
        fileName, noiseTag, currentTime, totalDuration, latencyMs));
    set(hBar, 'YData', pct);
    set(hTimeline, 'XData', timeHistory, 'YData', probHistory);
    set(hConfirmedPts, 'XData', timeHistory, 'YData', detHistory);
    
    if isConfirmed
        set(hBar, 'FaceColor', [0.85 0.1 0.1]);
        set(hStatus, 'String', sprintf('SIREN CONFIRMED! (%.1f%%)', pct), 'Color', [0.85 0.0 0.0]);
    elseif consecutiveCount > 0
        set(hBar, 'FaceColor', [0.95 0.6 0.1]);
        set(hStatus, 'String', sprintf('Siren Suspected (%.1f%%) - Confirming %d/%d...', ...
            pct, consecutiveCount, consecutiveRequired), 'Color', [0.8 0.4 0.0]);
    else
        set(hBar, 'FaceColor', [0.2 0.6 0.2]);
        set(hStatus, 'String', 'Normal / No Siren Detected', 'Color', [0.1 0.5 0.1]);
    end
    
    stepIdx = stepIdx + 1;
    drawnow limitrate;
end

release(speakerOut);