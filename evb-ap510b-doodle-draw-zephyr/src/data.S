/* The trained files of the data folder, linked into the image as they are. */
	.section .rodata.doodle_data, "a"

	.balign 16
	.global doodle_weights
doodle_weights:
	.incbin "weights.bin"
	.global doodle_weights_end
doodle_weights_end:

	.balign 16
	.global doodle_samples
doodle_samples:
	.incbin "samples.bin"
	.global doodle_samples_end
doodle_samples_end:

	.balign 16
	.global doodle_tour_samples
doodle_tour_samples:
	.incbin "tour.bin"
	.global doodle_tour_samples_end
doodle_tour_samples_end:

	.balign 16
	.global doodle_pictures
doodle_pictures:
	.incbin "pictures.bin"
	.global doodle_pictures_end
doodle_pictures_end:

	.balign 16
	.global doodle_fingers
doodle_fingers:
	.incbin "fingers/triangle.txt"
	.byte 0
	.incbin "fingers/house.txt"
	.byte 0
	.incbin "fingers/seven.txt"
	.byte 0
	.incbin "fingers/scribble.txt"
	.byte 0
	.incbin "fingers/ambiq.txt"
	.byte 0
	.global doodle_fingers_end
doodle_fingers_end:
