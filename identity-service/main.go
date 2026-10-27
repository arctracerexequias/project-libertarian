package main

import (
	"context"
	"log"
	"os"

	"github.com/gin-gonic/gin"
	"github.com/service-marketplace/identity-service/internal/handler/http"
	"github.com/service-marketplace/identity-service/internal/passkey"
	"github.com/service-marketplace/identity-service/internal/repository/postgres"
	"github.com/service-marketplace/identity-service/internal/service"
	"github.com/service-marketplace/shared-contracts/pkg/database"
	"github.com/service-marketplace/shared-contracts/pkg/middleware"
)

func main() {
	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		dbURL = "postgres://user:password@localhost:5432/marketplace"
	}

	// Initialize Database
	dbPool, err := database.ConnectPostgres(context.Background(), dbURL)
	if err != nil {
		log.Fatalf("Failed to connect to database: %v", err)
	}
	defer dbPool.Close()

	// Initialize Layers (Dependency Injection)
	userRepo := postgres.NewUserRepository(dbPool)
	authService := service.NewAuthService(userRepo)
	authHandler := http.NewAuthHandler(authService)

	r := gin.Default()
	r.Use(middleware.RequireGateway())

	r.GET("/health", func(c *gin.Context) {
		c.JSON(200, gin.H{"status": "up", "service": "identity-service"})
	})

	webAuthn, err := passkey.Configure(os.Getenv("WEBAUTHN_RP_ID"), os.Getenv("WEBAUTHN_ORIGINS"), os.Getenv("WEBAUTHN_DEV_LOCALHOST") == "true")
	if err != nil {
		log.Fatalf("Invalid passkey configuration: %v", err)
	}
	passkeys := passkey.New(webAuthn, dbPool, userRepo, os.Getenv("JWT_SECRET"))
	go passkeys.Cleanup(context.Background())
	auth := r.Group("/auth")
	passkeys.RegisterRoutes(auth)
	{
		auth.POST("/register", authHandler.Register)
		auth.POST("/login", authHandler.Login)
		auth.GET("/profile", authHandler.GetProfile)
		auth.PUT("/profile", authHandler.UpdateProfile)
		auth.POST("/verify-me", authHandler.VerifyMe)

		auth.POST("/verification/request", middleware.RequireRole("provider"), authHandler.RequestVerification)
		boost := auth.Group("/boost", middleware.RequireRole("provider"))
		{
			boost.POST("/coverage", authHandler.PurchaseCoverageBoost)
			boost.POST("/roam", authHandler.PurchaseRoamBoost)
			boost.POST("/coverage/toggle", authHandler.ToggleCoverageBoost)
		}
	}

	port := os.Getenv("PORT")
	if port == "" {
		port = "8081"
	}

	log.Printf("Identity service starting on port %s", port)
	r.Run("0.0.0.0:" + port)
}
