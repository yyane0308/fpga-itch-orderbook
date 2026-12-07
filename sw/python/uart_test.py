import serial

PORT = "COM3"   # 改成你的 COM 埠

with serial.Serial(PORT, 115200, timeout=1) as ser:
    msg = b"Hello FPGA!"
    ser.write(msg)
    echo = ser.read(len(msg))

    print("sent:    ", msg)
    print("received:", echo)
    print("OK" if echo == msg else "MISMATCH")
