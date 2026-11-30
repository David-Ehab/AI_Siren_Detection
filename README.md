# AI-Based Emergency Vehicle Siren Detection & Smart Traffic Light Control

A real-time software simulation system built in **MATLAB, Simulink, and SUMO** that detects emergency vehicle sirens (ambulances, fire trucks, and police cars) from urban street noise and automatically preempts traffic lights to clear the emergency lane.

---

## System Overview

1. **Acoustic Feature Extraction (YAMNet):** Audio frames are preprocessed (`yamnetPreprocess`, 16 kHz, 64-band log-Mel spectrogram) and passed through a pretrained **YAMNet** network to extract 1,024-element embeddings, aggregated via `[Mean, Max]` temporal pooling into a **2,048-feature vector**.
2. **Neural Classifier:** A regularized feedforward neural network (`2048 -> 256 -> 64 -> 2`) trained on **UrbanSound8K** (10-Fold Cross-Validation with zero `fsID` data leakage) classifies siren vs. background street noise at an optimal decision threshold of **0.55**.
3. **Real-Time Decision & Stabilization:** Uses 2-step consecutive confirmation, automatic room silence calibration, and sudden-pause buffer flushing to prevent false alarms from car horns or ambient noise.
4. **Closed-Loop Traffic Preemption (Simulink + SUMO):** Simulink streams live audio decisions (`isEmergency`) to a Python **TraCI** bridge inside `sim1/`, switching the target intersection signal to green and instructing nearby civilian vehicles within `35 m` to yield.

---

## Performance Summary (10-Fold Cross-Validation on UrbanSound8K)

| Metric | Score (`Threshold = 0.55`) |
| :--- | :---: |
| **Overall Accuracy** | **97.72%** |
| **Precision** | **90.47%** |
| **Recall (Sensitivity)** | **87.84%** |
| **F1-Score** | **89.13%** |
| **ROC-AUC** | **98.53%** |
| **Inference Latency** | **8 – 50 ms** (~15 ms typical) |
| **SUMO Switching Delay (`TraCI`)** | **19.2 – 25.7 ms** (avg) |

---

## Repository Structure

```text
AI_Siren_Detection/
├── README.md
├── Model_YAMNet_NEWCNN/                  # Main Production System, Simulink & Testing Scripts
│   ├── Model_YAMNet_NEWCNN.mat           # Final trained neural classifier & normalization parameters
│   ├── Experiment_Data_and_Model.mat     # Full experiment checkpoint & model data
│   ├── Simulink.slx                      # Real-time Simulink model (Audio In -> Siren_Decision -> Traffic_Controller)
│   ├── detectSirenStep.m                 # MATLAB Function block inference & state logic
│   ├── Controlled_SNR_Mixing.m           # Interactive SNR (-5 dB to +10 dB) noise-mixing testing GUI
│   ├── Real_World_Field_Recording.m      # Standalone real-time live microphone detection script
│   ├── Real_Sumo.m                       # MATLAB–SUMO state synchronization script
│   ├── realtimeSumoMonitor.m             # Live Simulink vs. SUMO switching delay monitor (ms)
│   ├── Metrics_Table.csv                 # Threshold sweep evaluation metrics
│   ├── Evaluation_Plots.png              # Confusion Matrix, ROC-AUC, and PR-AUC curves
│   ├── Threshold_Curve_001.png           # Threshold sensitivity analysis (0.01 to 0.80)
│   └── Mel_Spectrogram_Comparison.png    # Spectral signature comparison (Siren vs. Car Horn)
│
├── Experiments/                          # 10-Fold Cross-Validation Logs & History
│   ├── 2026-11-23_10-57-32_YAMNet_256_64_10FoldCV/
│   └── All_Experiments_History.csv
│
├── sim1/                                 # SUMO Intersection Network, Routes & Python TraCI Bridge
│
└── Root Reference Scripts & Features/    # Standalone training, feature extraction & plotting scripts
    ├── YAMNet_Features.mat               # Extracted UrbanSound8K [Mean, Max] YAMNet embeddings
    ├── trainedSirenModel_YAMNet.mat      # Saved standalone trained model
    ├── code 1.txt – Code 5.txt           # Feature extraction & 10-Fold CV training scripts
    ├── SNR code.txt                      # Reference SNR testing script
    ├── Test Code.txt                     # Reference live microphone script
    └── curves code.txt                   # ROC, PR, and threshold plotting script
```

---

## Prerequisites

* **MATLAB (R2024b)** with:
  * Audio Toolbox & *Audio Toolbox Model for YAMNet Network*
  * Deep Learning Toolbox
  * Signal Processing Toolbox
  * Simulink
* **SUMO (Simulation of Urban MObility)** installed and added to system `PATH`
* **Python 3.8+** with `traci` and `sumolib` installed
* **UrbanSound8K Dataset (Optional):** Only required if retraining from raw audio files; pre-extracted features (`YAMNet_Features.mat`) and final trained model weights (`Model_YAMNet_NEWCNN.mat`) are already included in this repository.

---

## How to Run

### 1. Interactive SNR Noise-Mixing Test
1. Open MATLAB and navigate to `Model_YAMNet_NEWCNN/`.
2. Run `Controlled_SNR_Mixing.m`.
3. Load a siren audio file and optional background noise files (`cars`, `car horns`), adjust the SNR slider (`-5 dB` to `+10 dB`), and observe the live Mel-Spectrogram and detection probability timeline.

### 2. Standalone Live Microphone Test
1. Navigate to `Model_YAMNet_NEWCNN/` in MATLAB.
2. Run `Real_World_Field_Recording.m`.
3. Wait **2.4 seconds** during startup for automatic room silence calibration, then play a siren sound near the microphone.

### 3. Full Closed-Loop Simulation (Simulink + SUMO)
1. Open a terminal inside `sim1/` and launch the Python SUMO TraCI controller.
2. In MATLAB (`Model_YAMNet_NEWCNN/`), open `Simulink.slx` and click **Run** (`Stop Time = inf`), optionally running `realtimeSumoMonitor.m` to measure switching latency in milliseconds.
3. When a siren is confirmed (`isEmergency = 1`), the SUMO intersection traffic light switches to green for the approaching emergency vehicle and clears blocking traffic.

---

## Team Members & Supervision

**Course:** EEC 290 — Higher Technological Institute (HTI), Tenth of Ramadan City  
**Supervised by:** Dr. Ashraf Ramadan

| Student Name | Student ID |
| :--- | :---: |
| Amen Ahmed Mostafa | 20220063 |
| David Ehab Karam | 20220073 |
| Mostafa Abdelnaser Hussian | 20220114 |
| Ahmed Mohamed Abd EL-Sattar | 20220123 |
| Mohamed Ashraf Ali | 20233022 |
