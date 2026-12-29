#pragma once
// The menu mentions Video even with NO_VIDEO set. The single-level study
// has no movie streams and links no video decoder.
struct Video {
    enum Format { PC, PSX } format = PC;
    bool isPlaying = false;
    Texture *frameTex[2] = {};
    float stepTimer = 0, step = 1;
    Video(Stream *stream, TR::LevelID) { delete stream; }
    void update() {}
    void render() {}
};
