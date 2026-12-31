package core

import "time"

type actionEnvelope struct {
	Action       string `json:"action"`
	Incognito    string `json:"incognito"`
	Clear        bool   `json:"clear"`
	Session      string `json:"session"`
	Sequence     int64  `json:"sequence"`
	started      time.Time
	privacyEpoch uint64
}

type actionAuthorization struct {
	Source  string       `json:"source"`
	Board   string       `json:"board"`
	Command string       `json:"command"`
	Drama   LibraryDrama `json:"drama"`
	Chapter Chapter      `json:"chapter"`
}

func actionSource(envelope actionEnvelope, source string) string {
	if source != "" {
		return canonicalProviderSource(source)
	}
	if envelope.Action == "soraniAccount" {
		return "sorani"
	}
	return ""
}

func authorizeAction(action string, request actionAuthorization) error {
	switch action {
	case "recommendations", "cachedRecommendations", "suggestions", "soraniAccount", "sourceAccount":
		if !nativeSourceAvailable(actionSource(actionEnvelope{Action: action}, request.Source)) {
			return errNativeBuildSource
		}
	case "rankings":
		board, found := findRankingBoard(request.Board)
		if !found || !nativeSourceAvailable(board.Source) {
			return errNativeBuildSource
		}
	case "catalog", "cached", "categories":
		if !nativeSourceAvailable(request.Source) {
			return errNativeBuildSource
		}
	case "cast":
		if request.Command == "play" && !nativeChapterAvailable(request.Drama, request.Chapter) {
			return errNativeBuildSource
		}
	case "cover", "prepareCover", "detail", "seasons", "metadata", "followCheck", "followSeasons", "resolve", "preload", "enqueueDownloads", "localPlayback":
		if !nativeDramaAvailable(request.Drama) {
			return errNativeBuildSource
		}
		if (action == "resolve" || action == "preload") && !nativeChapterAvailable(request.Drama, request.Chapter) {
			return errNativeBuildSource
		}
	}
	return nil
}
