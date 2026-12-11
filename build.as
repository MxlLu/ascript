{
  "name": "ios_agent_demo",
  "version": "1.0.0",
  "platform": "ios",
  "entry": "main.py",
  "driver": {
    "mode": "agent",
    "fallback_mode": "hid",
    "host_url": "http://192.168.1.100:8765",
    "ios_min_version": "15.0"
  },
  "vision": {
    "ocr_engine": "rapidocr",
    "base_resolution": [1170, 2532],
    "multi_scale": true
  },
  "deps": [
    "requests",
    "pillow",
    "opencv-python",
    "numpy"
  ]
}
