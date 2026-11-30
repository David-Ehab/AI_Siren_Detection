% =========================================================================
% الاختبار الحي بالميكروفون: عتبة واحدة ثابتة + معايرة تلقائية للصمت
% الموديل: C:\Users\David Ehab\Downloads\New Model\Model_YAMNet_NEWCNN\Model_YAMNet_NEWCNN.mat
% الربط مع SUMO عبر ملف: C:\Users\David Ehab\Downloads\sim\tls_cmd.txt
% =========================================================================

clear; clc; close all;

modelPath = 'C:\Users\David Ehab\Downloads\New Model\Model_YAMNet_NEWCNN\Model_YAMNet_NEWCNN.mat';
assert(isfile(modelPath), 'ملف الموديل غير موجود: %s', modelPath);

fprintf('جاري تحميل YAMNet والموديل المدرب من المسار الجديد...\n');
load(modelPath, 'trainedNet', 'classes', 'sirenCol');

netYAM = audioPretrainedNetwork("yamnet");
gapIdx = find(arrayfun(@(l) isa(l, 'nnet.cnn.layer.GlobalAveragePooling2DLayer'), netYAM.Layers), 1, 'last');
featLayer = netYAM.Layers(gapIdx).Name;

% إعداد العتبة الواحدة (اختر نقطة واحدة من جدول 10-Fold CV):
% 0.55 -> توازن رسمي (Rec 88.48% | Prec 89.84% | Acc 97.71%)
% 0.40 -> حساسية أعلى (Rec 92.03% | Prec 84.24% | Acc 97.32%)
% 0.25 -> أقصى حساسية (Rec 95.05% | Prec 71.73% | Acc 95.49%)
detectionThreshold = 0.55;
consecutiveRequired = 2; % نافذتين متتاليتين للتأكيد (0.6 ثانية)

fsTarget = 22050;
winSamples = 3 * fsTarget;
stepTime = 0.30;
stepSamples = round(stepTime * fsTarget);

micReader = audioDeviceReader('SampleRate', fsTarget, ...
    'SamplesPerFrame', stepSamples, ...
    'OutputDataType', 'double');

audioBuffer = zeros(winSamples, 1);
consecutiveCount = 0;
prevRMS = 0;
lockoutCnt = 0;

% متغيرات المعايرة التلقائية لصمت الغرفة (أول 2.4 ثانية)
warmupTotal = 8;
warmupStep = 0;
noiseRmsSamples = [];
noisePeakSamples = [];
silenceRMSThresh = 0.001;
minPeakGate = 0.005;

dummyS = yamnetPreprocess(zeros(winSamples, 1), fsTarget);
[tFrames, nBands] = size(dummyS(:,:,1,1));

fig = figure('Color', 'w', 'Position', [100, 100, 960, 560], ...
    'Name', 'Live Siren Detection - Single Threshold YAMNet', 'NumberTitle', 'off');

subplot(2, 1, 1);
hImg = imagesc(1:tFrames, 1:nBands, repmat(-7, nBands, tFrames));
axis xy; colormap(jet); colorbar; caxis([-7, 3]);
hSpecTitle = title('جاري قياس مستوى صمت الغرفة (ابق هادئاً لثانيتين)...', ...
    'FontSize', 11, 'FontWeight', 'bold');
xlabel('Time Frames'); ylabel('Mel Band (1-64)');

subplot(2, 1, 2);
hBar = bar(1, 0, 0.35, 'FaceColor', [0.2 0.6 0.2]);
ylim([0 100]); xlim([0.5 1.5]); hold on;
yline(detectionThreshold * 100, '--r', ...
    sprintf('Threshold (%.0f%%)', detectionThreshold * 100), ...
    'LineWidth', 2.0, 'FontWeight', 'bold');
ylabel('Siren Probability (%)'); set(gca, 'XTick', []);
hStatus = title('معايرة الصمت...', 'FontSize', 12, 'FontWeight', 'bold', 'Color', [0.5 0.5 0.5]);
grid on;

% إعداد ملف التواصل مع SUMO
cmdFile = 'D:\sim1\tls_cmd.txt';
lastCmd = '';
fid = fopen(cmdFile, 'w');
if fid ~= -1
    fprintf(fid, 'R');
    fclose(fid);
    lastCmd = 'R';
end

fprintf('ابق صامتاً لمدة ثانيتين لمعايرة المايك تلقائياً (Threshold = %.2f)...\n', detectionThreshold);

while ishandle(fig)
    newFrame = micReader();
    if size(newFrame, 2) > 1, newFrame = mean(newFrame, 2); end
    
    tStart = tic;
    newFrameRMS = rms(newFrame);
    newFramePk = max(abs(newFrame));
    
    % 1. مرحلة المعايرة التلقائية للصمت
    if warmupStep < warmupTotal
        warmupStep = warmupStep + 1;
        if warmupStep >= 3
            noiseRmsSamples(end+1) = newFrameRMS; %#ok<SAGROW>
            noisePeakSamples(end+1) = newFramePk; %#ok<SAGROW>
        end
        if warmupStep == warmupTotal
            ambientRMS = max(noiseRmsSamples);
            ambientPeak = max(noisePeakSamples);
            silenceRMSThresh = max(0.00015, ambientRMS * 2.8);
            minPeakGate = max(0.00080, ambientPeak * 2.8);
            fprintf('تمت المعايرة: RMS الغرفة = %.5f | بوابة الصمت = %.5f\n', ...
                ambientRMS, silenceRMSThresh);
        end
        prevRMS = newFrameRMS;
        drawnow limitrate;
        continue;
    end
    
    % 2. حماية التوقف المفاجئ للصوت
    isSuddenPause = (newFrameRMS < 0.25 * prevRMS) && ...
        (prevRMS > silenceRMSThresh * 3);
    if isSuddenPause
        audioBuffer = zeros(winSamples, 1);
        lockoutCnt = 3;
        consecutiveCount = 0;
        fprintf('توقف مفاجئ للصوت - تم تصفير الذاكرة!\n');
    end
    prevRMS = newFrameRMS;
    
    audioBuffer = [audioBuffer(stepSamples+1:end); newFrame];
    pkBuffer = max(abs(audioBuffer));
    
    % 3. بوابة الصمت أو التصنيف بالعتبة الواحدة
    if lockoutCnt > 0
        lockoutCnt = lockoutCnt - 1;
        pSiren = 0;
        consecutiveCount = 0;
        set(hImg, 'CData', repmat(-7, nBands, tFrames));
    elseif (newFrameRMS < silenceRMSThresh) || (pkBuffer < minPeakGate)
        pSiren = 0;
        consecutiveCount = max(0, consecutiveCount - 1);
        set(hImg, 'CData', repmat(-7, nBands, tFrames));
    else
        audioNorm = audioBuffer / pkBuffer;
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
        
        if pSiren >= detectionThreshold
            consecutiveCount = min(consecutiveRequired + 1, consecutiveCount + 1);
        else
            consecutiveCount = max(0, consecutiveCount - 1);
        end
    end
    
    latencyMs = toc(tStart) * 1000;
    set(hSpecTitle, 'String', sprintf('Mic RMS: %.5f | Silence Gate: %.5f | Inference: %.1f ms', ...
        newFrameRMS, silenceRMSThresh, latencyMs));
    
    pct = pSiren * 100;
    set(hBar, 'YData', pct);
    
    if consecutiveCount >= consecutiveRequired
        set(hBar, 'FaceColor', [0.85 0.1 0.1]);
        set(hStatus, 'String', sprintf('SIREN CONFIRMED! (%.1f%%)', pct), ...
            'Color', [0.85 0.0 0.0]);
        currentCmd = 'G';
    elseif consecutiveCount > 0
        set(hBar, 'FaceColor', [0.95 0.6 0.1]);
        set(hStatus, 'String', sprintf('اشتباه سرينة (%.1f%%) - تأكيد %d/%d...', ...
            pct, consecutiveCount, consecutiveRequired), ...
            'Color', [0.8 0.4 0.0]);
        currentCmd = 'R';
    else
        set(hBar, 'FaceColor', [0.2 0.6 0.2]);
        set(hStatus, 'String', 'الوضع طبيعي / صمت...', ...
            'Color', [0.1 0.5 0.1]);
        currentCmd = 'R';
    end
    
    % إرسال الأمر لـ SUMO عند تغير الحالة فقط
    if ~strcmp(currentCmd, lastCmd)
        fid = fopen(cmdFile, 'w');
        if fid ~= -1
            fprintf(fid, '%s', currentCmd);
            fclose(fid);
            lastCmd = currentCmd;
        end
    end
    
    drawnow limitrate;
end

release(micReader);

% إعادة الإشارة للوضع الطبيعي عند إغلاق نافذة الماتلاب
fid = fopen(cmdFile, 'w');
if fid ~= -1
    fprintf(fid, 'R');
    fclose(fid);
end